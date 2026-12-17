package task_test

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"

	"github.com/vanvan-program/magnet-downloader/core/pkg/config"
	"github.com/vanvan-program/magnet-downloader/core/pkg/engine"
	"github.com/vanvan-program/magnet-downloader/core/pkg/model"
	"github.com/vanvan-program/magnet-downloader/core/pkg/store"
	"github.com/vanvan-program/magnet-downloader/core/pkg/task"
)

func buildTorrent(t *testing.T, root string) (infoHash string, infoBytes []byte) {
	t.Helper()
	info := metainfo.Info{PieceLength: 32 * 1024}
	if err := info.BuildFromFilePath(root); err != nil {
		t.Fatalf("BuildFromFilePath: %v", err)
	}
	infoBytes, err := bencode.Marshal(info)
	if err != nil {
		t.Fatalf("marshal info: %v", err)
	}
	mi := metainfo.MetaInfo{InfoBytes: infoBytes}
	ih := mi.HashInfoBytes()
	return ih.HexString(), infoBytes
}

func waitFor(t *testing.T, timeout time.Duration, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func newPayload(t *testing.T, size int) []byte {
	t.Helper()
	b := make([]byte, size)
	if _, err := rand.Read(b); err != nil {
		t.Fatal(err)
	}
	return b
}

// startSeeder creates a torrent from rootPath and seeds it from seedDir (the parent
// layout expected by storage.NewFile: seedDir/<name>).
func startSeeder(t *testing.T, base, seedDir, rootPath string) (*engine.Engine, string, []byte) {
	t.Helper()
	infoHash, infoBytes := buildTorrent(t, rootPath)
	cfg := config.Default(seedDir)
	cfg.EnableDHT = false
	cfg.EnableUPnP = false
	cfg.SeedRatioLimit = 0
	eng, err := engine.Open(cfg, filepath.Join(base, "seed-data"))
	if err != nil {
		t.Fatalf("open seeder engine: %v", err)
	}
	t.Cleanup(func() { _ = eng.Close() })

	tor, err := eng.Add(engine.AddParams{
		InfoHash:    infoHash,
		DisplayName: filepath.Base(rootPath),
		SavePath:    seedDir,
		InfoBytes:   infoBytes,
	})
	if err != nil {
		t.Fatalf("seeder add: %v", err)
	}
	eng.StartDownload(tor)
	waitFor(t, 15*time.Second, "seeder to verify existing data", func() bool {
		return tor.Length() > 0 && tor.BytesCompleted() >= tor.Length()
	})
	return eng, infoHash, infoBytes
}

func newDownloader(t *testing.T, base string) (*task.Manager, config.Config, string) {
	t.Helper()
	dlDir := filepath.Join(base, "downloads")
	cfg := config.Default(dlDir)
	cfg.EnableDHT = false
	cfg.EnableUPnP = false
	cfg.SeedRatioLimit = 0
	cfg.SeedTimeLimitMin = 0
	cfg.Trackers = []string{} // no public trackers in tests

	st, err := store.Open(filepath.Join(base, "downloads.db"))
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { _ = st.Close() })
	eng, err := engine.Open(cfg, filepath.Join(base, "dl-data"))
	if err != nil {
		t.Fatalf("open downloader engine: %v", err)
	}
	t.Cleanup(func() { _ = eng.Close() })

	mgr, err := task.New(eng, st, cfg, "")
	if err != nil {
		t.Fatalf("new manager: %v", err)
	}
	mgr.MetaTimeout = 10 * time.Second
	mgr.Start()
	t.Cleanup(mgr.Stop)
	return mgr, cfg, dlDir
}

func TestMagnetDownloadLoopback(t *testing.T) {
	base := t.TempDir()
	seedDir := filepath.Join(base, "seed")
	if err := os.MkdirAll(seedDir, 0o755); err != nil {
		t.Fatal(err)
	}
	payload := newPayload(t, 1024*1024+123)
	payloadPath := filepath.Join(seedDir, "payload.bin")
	if err := os.WriteFile(payloadPath, payload, 0o644); err != nil {
		t.Fatal(err)
	}

	seeder, infoHash, _ := startSeeder(t, base, seedDir, payloadPath)
	mgr, _, dlDir := newDownloader(t, base)

	uri := "magnet:?xt=urn:btih:" + infoHash + "&dn=payload.bin"
	added, err := mgr.AddMagnet(uri, dlDir)
	if err != nil {
		t.Fatalf("AddMagnet: %v", err)
	}
	if added.Status != model.StatusParsing {
		t.Fatalf("expected parsing, got %s", added.Status)
	}

	// Adding the same magnet again returns the existing task.
	dup, err := mgr.AddMagnet(uri, dlDir)
	if err != nil || dup.ID != added.ID {
		t.Fatalf("duplicate add should return existing task: id=%d err=%v", dup.ID, err)
	}

	// Link the two in-process clients so metadata can be exchanged over loopback.
	dt := mgr.Torrent(added.ID)
	if dt == nil {
		t.Fatal("downloader torrent missing")
	}
	dt.AddClientPeer(seeder.Client())

	waitFor(t, 15*time.Second, "metadata pending", func() bool {
		got, _ := mgr.Get(added.ID)
		return got != nil && got.Status == model.StatusPending
	})
	got, _ := mgr.Get(added.ID)
	if len(got.Files) != 1 {
		t.Fatalf("expected 1 file, got %+v", got.Files)
	}
	if got.Files[0].Size != int64(len(payload)) {
		t.Fatalf("file size = %d, want %d", got.Files[0].Size, len(payload))
	}
	if len(got.Metainfo) == 0 {
		t.Fatal("metainfo bytes were not captured")
	}

	// Pausing while pending must not start the download; resuming returns to pending.
	if _, err := mgr.Pause(added.ID); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	if g, _ := mgr.Get(added.ID); g.Status != model.StatusPaused {
		t.Fatalf("expected paused, got %s", g.Status)
	}
	if _, err := mgr.Resume(added.ID); err != nil {
		t.Fatalf("Resume: %v", err)
	}
	if g, _ := mgr.Get(added.ID); g.Status != model.StatusPending {
		t.Fatalf("expected pending after resume, got %s", g.Status)
	}

	// Confirm selection and wait for the download to finish.
	if _, err := mgr.ConfirmTask(added.ID, []int{0}); err != nil {
		t.Fatalf("ConfirmTask: %v", err)
	}
	waitFor(t, 30*time.Second, "download done", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && (g.Status == model.StatusDone || g.Status == model.StatusSeeding)
	})

	out, err := os.ReadFile(filepath.Join(dlDir, "payload.bin"))
	if err != nil {
		t.Fatalf("read downloaded file: %v", err)
	}
	if sha256.Sum256(out) != sha256.Sum256(payload) {
		t.Fatalf("downloaded content mismatch: got %d bytes, want %d", len(out), len(payload))
	}

	final, _ := mgr.Get(added.ID)
	if final.Progress < 0.999 {
		t.Fatalf("progress = %v, want 1", final.Progress)
	}
	if final.Downloaded <= 0 {
		t.Fatalf("downloaded counter = %d", final.Downloaded)
	}

	// Removing with deleteFiles must clean up the payload.
	if err := mgr.Remove(added.ID, true); err != nil {
		t.Fatalf("Remove: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dlDir, "payload.bin")); !os.IsNotExist(err) {
		t.Fatalf("expected payload to be deleted, stat err=%v", err)
	}
	if _, err := mgr.Get(added.ID); err == nil {
		t.Fatal("task should be gone after Remove")
	}
}

func TestTorrentFileDownloadLoopback(t *testing.T) {
	base := t.TempDir()
	seedDir := filepath.Join(base, "seed")
	if err := os.MkdirAll(seedDir, 0o755); err != nil {
		t.Fatal(err)
	}
	payload := newPayload(t, 700*1024+55)
	payloadPath := filepath.Join(seedDir, "from_torrent.bin")
	if err := os.WriteFile(payloadPath, payload, 0o644); err != nil {
		t.Fatal(err)
	}

	seeder, _, infoBytes := startSeeder(t, base, seedDir, payloadPath)
	mgr, _, dlDir := newDownloader(t, base)

	// Wrap the info dict into a real .torrent file (metainfo) as a user would pick.
	mi := metainfo.MetaInfo{InfoBytes: infoBytes}
	var torrentBuf bytes.Buffer
	if err := mi.Write(&torrentBuf); err != nil {
		t.Fatalf("write metainfo: %v", err)
	}
	torrentBytes := torrentBuf.Bytes()

	// Add via .torrent bytes: metadata is available immediately, no wait needed.
	added, err := mgr.AddTorrentFile(torrentBytes, dlDir)
	if err != nil {
		t.Fatalf("AddTorrentFile: %v", err)
	}
	if added.Status != model.StatusPending {
		t.Fatalf("expected pending right after AddTorrentFile, got %s", added.Status)
	}
	if len(added.Files) != 1 || added.Files[0].Path != "from_torrent.bin" {
		t.Fatalf("unexpected files: %+v", added.Files)
	}

	dt := mgr.Torrent(added.ID)
	if dt == nil {
		t.Fatal("torrent not registered")
	}
	dt.AddClientPeer(seeder.Client())

	if _, err := mgr.ConfirmTask(added.ID, []int{0}); err != nil {
		t.Fatalf("ConfirmTask: %v", err)
	}
	waitFor(t, 30*time.Second, "torrent-file download done", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && (g.Status == model.StatusDone || g.Status == model.StatusSeeding)
	})

	out, err := os.ReadFile(filepath.Join(dlDir, "from_torrent.bin"))
	if err != nil {
		t.Fatalf("read downloaded file: %v", err)
	}
	if !bytes.Equal(out, payload) {
		t.Fatal("downloaded content mismatch for torrent-file task")
	}

	// Adding the same torrent again must dedupe by info hash.
	dup, err := mgr.AddTorrentFile(torrentBytes, dlDir)
	if err != nil || dup.ID != added.ID {
		t.Fatalf("duplicate torrent add should return existing task: id=%d err=%v", dup.ID, err)
	}

	// Invalid torrent bytes must be rejected with INVALID_TORRENT.
	if _, err := mgr.AddTorrentFile([]byte("garbage"), dlDir); err == nil {
		t.Fatal("expected error for invalid torrent bytes")
	}
}

// A partially selected file that finishes while the task is seeding must be
// promoted from "<name>.part" to its final name (anacrolix part-file storage).
func TestPartialSelectionPromotesPartFileWhenSeeding(t *testing.T) {
	base := t.TempDir()
	seedDir := filepath.Join(base, "seed")
	packDir := filepath.Join(seedDir, "pack")
	if err := os.MkdirAll(packDir, 0o755); err != nil {
		t.Fatal(err)
	}
	a := newPayload(t, 300*1024+11)
	b := newPayload(t, 210*1024+7)
	c := newPayload(t, 180*1024+3)
	for name, data := range map[string][]byte{"a.bin": a, "b.bin": b, "c.bin": c} {
		if err := os.WriteFile(filepath.Join(packDir, name), data, 0o644); err != nil {
			t.Fatal(err)
		}
	}

	seeder, infoHash, _ := startSeeder(t, base, seedDir, packDir)

	dlDir := filepath.Join(base, "downloads")
	cfg := config.Default(dlDir)
	cfg.EnableDHT = false
	cfg.EnableUPnP = false
	// Default behaviour: stop right after the download (no seeding).
	cfg.Trackers = []string{}
	st, err := store.Open(filepath.Join(base, "downloads.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = st.Close() })
	eng, err := engine.Open(cfg, filepath.Join(base, "dl-data"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = eng.Close() })
	mgr, err := task.New(eng, st, cfg, "")
	if err != nil {
		t.Fatal(err)
	}
	mgr.MetaTimeout = 10 * time.Second
	mgr.Start()
	t.Cleanup(mgr.Stop)

	added, err := mgr.AddMagnet("magnet:?xt=urn:btih:"+infoHash+"&dn=pack", dlDir)
	if err != nil {
		t.Fatal(err)
	}
	mgr.Torrent(added.ID).AddClientPeer(seeder.Client())
	waitFor(t, 15*time.Second, "metadata pending", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && g.Status == model.StatusPending
	})
	// Select only the middle file b.bin.
	if _, err := mgr.ConfirmTask(added.ID, []int{1}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 30*time.Second, "task done", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && (g.Status == model.StatusSeeding || g.Status == model.StatusDone)
	})

	finalPath := filepath.Join(dlDir, "pack", "b.bin")
	got, err := os.ReadFile(finalPath)
	if err != nil {
		t.Fatalf("final file %s missing (part file left behind?): %v", finalPath, err)
	}
	if !bytes.Equal(got, b) {
		t.Fatal("b.bin content mismatch")
	}
	// No .part files may remain once the selected file is complete.
	var parts []string
	_ = filepath.Walk(dlDir, func(path string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() && filepath.Ext(path) == ".part" {
			parts = append(parts, path)
		}
		return nil
	})
	if len(parts) > 0 {
		t.Fatalf("unexpected leftover .part files: %v", parts)
	}
}

// After a task finishes, the user must still be able to pick additional files
// and have them downloaded without removing and re-adding the task.
func TestUpdateSelectionAfterDone(t *testing.T) {
	base := t.TempDir()
	seedDir := filepath.Join(base, "seed")
	packDir := filepath.Join(seedDir, "pack")
	if err := os.MkdirAll(packDir, 0o755); err != nil {
		t.Fatal(err)
	}
	a := newPayload(t, 240*1024+13)
	b := newPayload(t, 200*1024+5)
	c := newPayload(t, 170*1024+9)
	for name, data := range map[string][]byte{"a.bin": a, "b.bin": b, "c.bin": c} {
		if err := os.WriteFile(filepath.Join(packDir, name), data, 0o644); err != nil {
			t.Fatal(err)
		}
	}

	seeder, infoHash, _ := startSeeder(t, base, seedDir, packDir)
	mgr, _, dlDir := newDownloader(t, base)

	added, err := mgr.AddMagnet("magnet:?xt=urn:btih:"+infoHash+"&dn=pack", dlDir)
	if err != nil {
		t.Fatal(err)
	}
	mgr.Torrent(added.ID).AddClientPeer(seeder.Client())
	waitFor(t, 15*time.Second, "metadata pending", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && g.Status == model.StatusPending
	})
	if _, err := mgr.ConfirmTask(added.ID, []int{0}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 30*time.Second, "first download done", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && g.Status == model.StatusDone
	})
	if got, err := os.ReadFile(filepath.Join(dlDir, "pack", "a.bin")); err != nil || !bytes.Equal(got, a) {
		t.Fatalf("a.bin missing or mismatched: err=%v", err)
	}
	if _, err := os.Stat(filepath.Join(dlDir, "pack", "c.bin")); err == nil {
		t.Fatal("c.bin should not exist before it is selected")
	}

	// Re-open the finished task and add c.bin to the selection.
	updated, err := mgr.UpdateSelection(added.ID, []int{0, 2})
	if err != nil {
		t.Fatalf("UpdateSelection: %v", err)
	}
	if updated.Status != model.StatusDownloading {
		t.Fatalf("expected downloading after UpdateSelection, got %s", updated.Status)
	}
	if len(updated.Selected) != 2 || !updated.Files[2].Selected || updated.Files[1].Selected {
		t.Fatalf("selection not applied: %+v", updated.Files)
	}
	// The restored torrent is a fresh handle; link it to the seeder again.
	if tor := mgr.Torrent(added.ID); tor != nil {
		tor.AddClientPeer(seeder.Client())
	} else {
		t.Fatal("torrent was not restored after UpdateSelection")
	}
	waitFor(t, 30*time.Second, "second download done", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && g.Status == model.StatusDone
	})

	gotC, err := os.ReadFile(filepath.Join(dlDir, "pack", "c.bin"))
	if err != nil {
		t.Fatalf("read c.bin: %v", err)
	}
	if !bytes.Equal(gotC, c) {
		t.Fatal("c.bin content mismatch")
	}
	// a.bin must still be intact and b.bin must still be skipped.
	if gotA, err := os.ReadFile(filepath.Join(dlDir, "pack", "a.bin")); err != nil || !bytes.Equal(gotA, a) {
		t.Fatalf("a.bin damaged after second pass: err=%v", err)
	}
	if _, err := os.Stat(filepath.Join(dlDir, "pack", "b.bin")); err == nil {
		t.Fatal("b.bin exists even though it was never selected")
	}
	var parts []string
	_ = filepath.Walk(dlDir, func(path string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() && filepath.Ext(path) == ".part" {
			parts = append(parts, path)
		}
		return nil
	})
	if len(parts) > 0 {
		t.Fatalf("unexpected leftover .part files: %v", parts)
	}
}

func TestSelectiveFileDownload(t *testing.T) {
	base := t.TempDir()
	seedDir := filepath.Join(base, "seed")
	packDir := filepath.Join(seedDir, "pack")
	if err := os.MkdirAll(packDir, 0o755); err != nil {
		t.Fatal(err)
	}
	a := newPayload(t, 300*1024)
	b := newPayload(t, 200*1024)
	if err := os.WriteFile(filepath.Join(packDir, "a.bin"), a, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(packDir, "b.bin"), b, 0o644); err != nil {
		t.Fatal(err)
	}

	seeder, infoHash, _ := startSeeder(t, base, seedDir, packDir)
	mgr, _, dlDir := newDownloader(t, base)

	added, err := mgr.AddMagnet("magnet:?xt=urn:btih:"+infoHash+"&dn=pack", dlDir)
	if err != nil {
		t.Fatalf("AddMagnet: %v", err)
	}
	dt := mgr.Torrent(added.ID)
	dt.AddClientPeer(seeder.Client())

	waitFor(t, 15*time.Second, "metadata pending", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && g.Status == model.StatusPending
	})
	got, _ := mgr.Get(added.ID)
	if len(got.Files) != 2 {
		t.Fatalf("expected 2 files, got %+v", got.Files)
	}
	if got.Files[0].Path != "a.bin" || got.Files[1].Path != "b.bin" {
		t.Fatalf("unexpected file order: %+v", got.Files)
	}

	// Select only a.bin; the task must complete without fetching b.bin fully.
	if _, err := mgr.ConfirmTask(added.ID, []int{0}); err != nil {
		t.Fatalf("ConfirmTask: %v", err)
	}
	waitFor(t, 30*time.Second, "selective download done", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && (g.Status == model.StatusDone || g.Status == model.StatusSeeding)
	})

	gotA, err := os.ReadFile(filepath.Join(dlDir, "pack", "a.bin"))
	if err != nil {
		t.Fatalf("read a.bin: %v", err)
	}
	if !bytes.Equal(gotA, a) {
		t.Fatal("a.bin content mismatch")
	}
	if info, err := os.Stat(filepath.Join(dlDir, "pack", "b.bin")); err == nil && info.Size() == int64(len(b)) {
		t.Fatal("b.bin was fully downloaded even though it was not selected")
	}
}

// A task that was still resolving metadata when the app closed must be
// re-added to the engine on restart (previously it stayed on "parsing"
// forever with no live torrent) and a metadata timeout must release the
// torrent instead of leaking it.
func TestRestoreParsingTaskResumesAndTimesOut(t *testing.T) {
	base := t.TempDir()
	dlDir := filepath.Join(base, "downloads")
	cfg := config.Default(dlDir)
	cfg.EnableDHT = false
	cfg.EnableUPnP = false
	cfg.Trackers = []string{}

	st, err := store.Open(filepath.Join(base, "tasks.db"))
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { _ = st.Close() })
	hash := "0123456789abcdef0123456789abcdef01234567"
	id, err := st.InsertTask(&model.Task{
		InfoHash: hash,
		Name:     "stuck.bin",
		Magnet:   "magnet:?xt=urn:btih:" + hash,
		SavePath: dlDir,
		Status:   model.StatusParsing,
		AddedAt:  time.Now().Unix(),
		Files:    []model.FileItem{},
		Selected: []int{},
	})
	if err != nil {
		t.Fatalf("insert parsing task: %v", err)
	}

	eng, err := engine.Open(cfg, filepath.Join(base, "dl-data"))
	if err != nil {
		t.Fatalf("open engine: %v", err)
	}
	t.Cleanup(func() { _ = eng.Close() })

	mgr, err := task.New(eng, st, cfg, "")
	if err != nil {
		t.Fatalf("new manager: %v", err)
	}
	if mgr.Torrent(id) == nil {
		t.Fatal("parsing task was not restored into the engine")
	}
	mgr.MetaTimeout = 400 * time.Millisecond
	mgr.Start()
	t.Cleanup(mgr.Stop)

	waitFor(t, 10*time.Second, "parsing task to time out", func() bool {
		g, _ := mgr.Get(id)
		return g != nil && g.Status == model.StatusError && g.ErrorCode == "METADATA_TIMEOUT"
	})
	if mgr.Torrent(id) != nil {
		t.Fatal("torrent was not released after metadata timeout")
	}
}

func TestUpdateConfigValidatesDownloadDir(t *testing.T) {
	base := t.TempDir()
	mgr, cfg, dlDir := newDownloader(t, base)

	// Empty / whitespace folder must keep the previous value.
	empty := cfg
	empty.DownloadDir = "   "
	if err := mgr.UpdateConfig(empty); err != nil {
		t.Fatalf("UpdateConfig(empty): %v", err)
	}
	if got := mgr.Config().DownloadDir; got != dlDir {
		t.Fatalf("empty downloadDir replaced with %q, want %q", got, dlDir)
	}

	// A new folder is created eagerly so later downloads cannot fail on it.
	newDir := filepath.Join(base, "new-downloads")
	next := cfg
	next.DownloadDir = newDir
	if err := mgr.UpdateConfig(next); err != nil {
		t.Fatalf("UpdateConfig(new): %v", err)
	}
	if info, err := os.Stat(newDir); err != nil || !info.IsDir() {
		t.Fatalf("new download folder was not created: %v", err)
	}
}

func TestRetryTaskInPlacePreservesIDAndSavePath(t *testing.T) {
	base := t.TempDir()
	mgr, _, dlDir := newDownloader(t, base)
	mgr.MetaTimeout = 300 * time.Millisecond

	customDir := filepath.Join(base, "custom-save")
	hash := "abcdef0123456789abcdef0123456789abcdef01"
	added, err := mgr.AddMagnet("magnet:?xt=urn:btih:"+hash+"&dn=retry.bin", customDir)
	if err != nil {
		t.Fatalf("AddMagnet: %v", err)
	}
	waitFor(t, 10*time.Second, "metadata timeout", func() bool {
		g, _ := mgr.Get(added.ID)
		return g != nil && g.Status == model.StatusError && g.ErrorCode == "METADATA_TIMEOUT"
	})

	// Change global download dir; Retry must still keep the task's original SavePath and ID.
	cfg := mgr.Config()
	cfg.DownloadDir = dlDir
	if err := mgr.UpdateConfig(cfg); err != nil {
		t.Fatalf("UpdateConfig: %v", err)
	}

	retried, err := mgr.Retry(added.ID)
	if err != nil {
		t.Fatalf("Retry: %v", err)
	}
	if retried.ID != added.ID {
		t.Fatalf("Retry changed ID: got %d, want %d", retried.ID, added.ID)
	}
	if retried.SavePath != customDir {
		t.Fatalf("Retry changed SavePath: got %q, want %q", retried.SavePath, customDir)
	}
	if retried.Status != model.StatusParsing {
		t.Fatalf("expected parsing after Retry, got %s", retried.Status)
	}
	if mgr.Torrent(added.ID) == nil {
		t.Fatal("expected live torrent after Retry")
	}
}
