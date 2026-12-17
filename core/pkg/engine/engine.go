// Package engine wraps anacrolix/torrent behind a small, stable surface that the
// task manager and both platform shells share.
package engine

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"os"
	"sync"
	"time"

	"github.com/anacrolix/generics"
	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/metainfo"
	"github.com/anacrolix/torrent/storage"
	tt "github.com/anacrolix/torrent/types"
	"golang.org/x/time/rate"

	"github.com/vanvan-program/magnet-downloader/core/pkg/config"
)

// Engine owns the single torrent client used by the application.
type Engine struct {
	client      *torrent.Client
	downLimiter *rate.Limiter
	upLimiter   *rate.Limiter

	mu              sync.Mutex
	samples         map[string]sampleState
	storages        map[*torrent.Torrent]io.Closer
	pieceCompletion storage.PieceCompletion
}

// FuncPieceCompletion adapts plain get/set callbacks to storage.PieceCompletion
// without tying engine directly to a specific database package. Close is a no-op
// because the underlying store outlives individual torrents.
type FuncPieceCompletion struct {
	GetFunc    func(infoHash string, index int) (complete bool, ok bool, err error)
	SetFunc    func(infoHash string, index int, complete bool) error
	DeleteFunc func(infoHash string, index int) error
}

func (f FuncPieceCompletion) Get(pk metainfo.PieceKey) (storage.Completion, error) {
	if f.GetFunc == nil {
		return storage.Completion{}, nil
	}
	complete, ok, err := f.GetFunc(pk.InfoHash.HexString(), pk.Index)
	return storage.Completion{Complete: complete, Ok: ok}, err
}

func (f FuncPieceCompletion) Set(pk metainfo.PieceKey, complete generics.Option[bool]) error {
	if !complete.Ok {
		if f.DeleteFunc == nil {
			return nil
		}
		return f.DeleteFunc(pk.InfoHash.HexString(), pk.Index)
	}
	if f.SetFunc == nil {
		return nil
	}
	return f.SetFunc(pk.InfoHash.HexString(), pk.Index, complete.Value)
}

func (f FuncPieceCompletion) Close() error { return nil }

// SetPieceCompletion installs a shared persistent piece completion backend used
// by subsequent Add calls. Passing nil reverts to in-memory tracking.
func (e *Engine) SetPieceCompletion(pc storage.PieceCompletion) {
	e.mu.Lock()
	e.pieceCompletion = pc
	e.mu.Unlock()
}

type sampleState struct {
	down, up int64
	at       time.Time
}

// AddParams describes a torrent to add. InfoBytes may be empty for a fresh magnet
// (metadata will be fetched from peers), or filled with a saved .torrent when restoring.
type AddParams struct {
	InfoHash    string
	DisplayName string
	Trackers    []string
	WebSeeds    []string
	Peers       []string // x.pe peer hints ("host:port")
	SavePath    string
	InfoBytes   []byte
}

// FileMeta is a snapshot of one file inside a torrent.
type FileMeta struct {
	Index     int
	Path      string
	Size      int64
	Completed int64
}

// Stats is a point-in-time sample of a torrent's progress.
type Stats struct {
	TotalSize    int64
	Downloaded   int64
	Uploaded     int64
	Missing      int64
	Peers        int
	Seeders      int
	DownloadRate int64
	UploadRate   int64
	Progress     float64
}

// Open creates the torrent client. dataDir stores client state; each torrent's
// payload is written under its own SavePath.
func Open(cfg config.Config, dataDir string) (*Engine, error) {
	cc := torrent.NewDefaultClientConfig()
	cc.DataDir = dataDir
	cc.ListenPort = cfg.ListenPort
	cc.NoDHT = !cfg.EnableDHT
	cc.NoDefaultPortForwarding = !cfg.EnableUPnP
	cc.Seed = true
	cc.DownloadRateLimiter = newLimiter(cfg.DownloadRateLimit)
	cc.UploadRateLimiter = newLimiter(cfg.UploadRateLimit)

	// More aggressive peer discovery/connection limits than the library
	// defaults (50 established / 25 half-open / 100 total half-open): mobile
	// and home networks often need to try many peers before finding fast ones.
	cc.EstablishedConnsPerTorrent = 80
	cc.HalfOpenConnsPerTorrent = 50
	cc.TotalHalfOpenConns = 200
	cc.TorrentPeersLowWater = 100
	cc.TorrentPeersHighWater = 1000
	cc.DialRateLimiter = rate.NewLimiter(50, 50)
	// Prefer encrypted handshakes (already the library default) so peers that
	// require MSE/PE and ISPs that throttle plain BitTorrent still connect.
	cc.HeaderObfuscationPolicy.Preferred = true
	cc.HeaderObfuscationPolicy.RequirePreferred = false
	if cfg.ProxyURL != "" {
		if u, err := url.Parse(cfg.ProxyURL); err == nil && u.Scheme != "" && u.Host != "" {
			cc.HTTPProxy = http.ProxyURL(u)
		}
	}

	cl, err := torrent.NewClient(cc)
	if err != nil {
		return nil, err
	}
	return &Engine{
		client:      cl,
		downLimiter: cc.DownloadRateLimiter,
		upLimiter:   cc.UploadRateLimiter,
		samples:     make(map[string]sampleState),
		storages:    make(map[*torrent.Torrent]io.Closer),
	}, nil
}

func newLimiter(bytesPerSec int64) *rate.Limiter {
	if bytesPerSec <= 0 {
		return rate.NewLimiter(rate.Inf, 4<<20)
	}
	burst := int(bytesPerSec)
	if burst < 256<<10 {
		burst = 256 << 10
	}
	return rate.NewLimiter(rate.Limit(bytesPerSec), burst)
}

// Add registers a magnet or a restored torrent. Data transfer is disabled until
// the caller explicitly starts download or seeding.
func (e *Engine) Add(p AddParams) (*torrent.Torrent, error) {
	var ih metainfo.Hash
	if err := ih.FromHexString(p.InfoHash); err != nil {
		return nil, fmt.Errorf("invalid info hash: %w", err)
	}
	if p.SavePath == "" {
		return nil, fmt.Errorf("save path is required")
	}
	if err := os.MkdirAll(p.SavePath, 0o755); err != nil {
		return nil, fmt.Errorf("create save path: %w", err)
	}
	// InfoBytes may be either a full .torrent file (metainfo, as persisted or
	// picked by the user) or a raw bencoded info dictionary. anacrolix expects
	// only the info dict, so unwrap metainfo here and pick up its trackers.
	infoBytes := p.InfoBytes
	trackers := p.Trackers
	if len(infoBytes) > 0 {
		if mi, err := metainfo.Load(bytes.NewReader(infoBytes)); err == nil && len(mi.InfoBytes) > 0 {
			infoBytes = mi.InfoBytes
			// Always merge the .torrent's announce list with the configured
			// trackers, so a restored torrent keeps both sources.
			for _, tier := range mi.UpvertedAnnounceList() {
				trackers = appendUnique(trackers, tier...)
			}
		}
	}
	// anacrolix only closes per-torrent storages through the ClientImplCloser
	// returned here, not the ClientImpl interface stored in the spec. Track it
	// ourselves so the bolt completion DB (and its file handle) is released.
	// Write directly to the final file names instead of anacrolix's "<name>.part"
	// staging files. Part files caused two user-visible problems: leftover
	// preallocated ".part" files for unselected neighbours, and failed
	// part→final renames ("file already exists") when a finished torrent was
	// re-added to fetch more files. Completion is kept in memory and rebuilt by
	// hash-checking existing data when a torrent is (re)opened.
	e.mu.Lock()
	pc := e.pieceCompletion
	e.mu.Unlock()
	if pc == nil {
		pc = storage.NewMapPieceCompletion()
	}
	st := storage.NewFileOpts(storage.NewFileClientOpts{
		ClientBaseDir:   p.SavePath,
		UsePartFiles:    generics.Some(false),
		PieceCompletion: pc,
		// Classic read/write IO: mmap preallocates every opened file to its
		// full length, which would turn a truncated unselected neighbour into a
		// full-size (sparse) file again.
		DisableMmap: true,
	})
	spec := &torrent.TorrentSpec{
		AddTorrentOpts: torrent.AddTorrentOpts{
			InfoHash:  ih,
			InfoBytes: infoBytes,
			Storage:   st,
		},
		DisplayName: p.DisplayName,
	}
	if len(trackers) > 0 {
		spec.Trackers = [][]string{trackers}
	}
	spec.Webseeds = p.WebSeeds
	spec.PeerAddrs = p.Peers

	t, isNew, err := e.client.AddTorrentSpec(spec)
	if err != nil {
		_ = st.Close()
		return nil, err
	}
	if isNew {
		e.mu.Lock()
		e.storages[t] = st
		e.mu.Unlock()
	} else {
		_ = st.Close()
	}
	// Stay idle until the user confirms file selection.
	t.DisallowDataDownload()
	t.DisallowDataUpload()
	return t, nil
}

// WaitInfo blocks until metadata is available or ctx expires.
func WaitInfo(ctx context.Context, t *torrent.Torrent) error {
	if t.Info() != nil {
		return nil
	}
	tick := time.NewTicker(150 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			if t.Info() != nil {
				return nil
			}
			return ctx.Err()
		case <-tick.C:
			if t.Info() != nil {
				return nil
			}
		}
	}
}

// MetainfoBytes serializes the torrent metadata as a .torrent file.
func MetainfoBytes(t *torrent.Torrent) ([]byte, error) {
	mi := t.Metainfo()
	var buf bytes.Buffer
	if err := mi.Write(&buf); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// Files lists the files of a torrent whose metadata is available.
func Files(t *torrent.Torrent) []FileMeta {
	fs := t.Files()
	out := make([]FileMeta, 0, len(fs))
	for i, f := range fs {
		out = append(out, FileMeta{Index: i, Path: f.DisplayPath(), Size: f.Length(), Completed: f.BytesCompleted()})
	}
	return out
}

// SelectFiles sets priorities: selected indices are wanted, everything else is skipped.
func SelectFiles(t *torrent.Torrent, selected []int) error {
	fs := t.Files()
	if len(fs) == 0 {
		return fmt.Errorf("torrent metadata is not ready")
	}
	want := make(map[int]bool, len(selected))
	for _, idx := range selected {
		if idx < 0 || idx >= len(fs) {
			return fmt.Errorf("file index %d out of range", idx)
		}
		want[idx] = true
	}
	for i, f := range fs {
		if want[i] {
			f.SetPriority(tt.PiecePriorityNormal)
		} else {
			f.SetPriority(tt.PiecePriorityNone)
		}
	}
	return nil
}

// StartDownload allows both downloading and uploading (upload helps tit-for-tat).
func (e *Engine) StartDownload(t *torrent.Torrent) {
	t.AllowDataDownload()
	t.AllowDataUpload()
}

// AddTrackers registers extra trackers on a live torrent so it can discover
// more peers without being removed and re-added.
func (e *Engine) AddTrackers(t *torrent.Torrent, trackers []string) {
	if t == nil || len(trackers) == 0 {
		return
	}
	// anacrolix deduplicates against the torrent's existing announce list.
	var added []string
	for _, tr := range trackers {
		if tr != "" {
			added = append(added, tr)
		}
	}
	if len(added) > 0 {
		t.AddTrackers([][]string{added})
	}
}

func appendUnique(list []string, items ...string) []string {
	seen := make(map[string]struct{}, len(list))
	for _, s := range list {
		seen[s] = struct{}{}
	}
	for _, s := range items {
		if s == "" {
			continue
		}
		if _, ok := seen[s]; ok {
			continue
		}
		seen[s] = struct{}{}
		list = append(list, s)
	}
	return list
}

// StartSeeding allows upload only.
func (e *Engine) StartSeeding(t *torrent.Torrent) { t.AllowDataUpload() }

// StopUpload stops uploading (used when a seed limit is reached).
func (e *Engine) StopUpload(t *torrent.Torrent) { t.DisallowDataUpload() }

// Pause freezes all transfer for a torrent.
func (e *Engine) Pause(t *torrent.Torrent) {
	t.DisallowDataDownload()
	t.DisallowDataUpload()
}

// Sample returns progress plus transfer rates computed since the previous sample.
func (e *Engine) Sample(t *torrent.Torrent) Stats {
	now := time.Now()
	key := t.InfoHash().HexString()
	down := t.BytesCompleted()
	total := t.Length()
	missing := t.BytesMissing()
	ts := t.Stats()
	up := ts.BytesWrittenData.Int64()

	s := Stats{
		TotalSize:  total,
		Downloaded: down,
		Uploaded:   up,
		Missing:    missing,
		Peers:      ts.ActivePeers,
		Seeders:    ts.ConnectedSeeders,
	}
	if total > 0 {
		s.Progress = math.Min(1, float64(down)/float64(total))
	}

	e.mu.Lock()
	if prev, ok := e.samples[key]; ok {
		dt := now.Sub(prev.at).Seconds()
		if dt > 0.05 {
			if d := down - prev.down; d > 0 {
				s.DownloadRate = int64(float64(d) / dt)
			}
			if u := up - prev.up; u > 0 {
				s.UploadRate = int64(float64(u) / dt)
			}
		}
	}
	e.samples[key] = sampleState{down: down, up: up, at: now}
	e.mu.Unlock()
	return s
}

// Drop removes a torrent from the client and releases its files.
func (e *Engine) Drop(t *torrent.Torrent) {
	if t == nil {
		return
	}
	e.mu.Lock()
	delete(e.samples, t.InfoHash().HexString())
	closer := e.storages[t]
	delete(e.storages, t)
	e.mu.Unlock()
	// Drop waits for the torrent's own storage writers to finish.
	t.Drop()
	if closer != nil {
		_ = closer.Close()
	}
}

// ApplyLimits updates the global rate limits at runtime (0 means unlimited).
func (e *Engine) ApplyLimits(down, up int64) {
	e.mu.Lock()
	defer e.mu.Unlock()
	applyLimiter(e.downLimiter, down)
	applyLimiter(e.upLimiter, up)
}

func applyLimiter(l *rate.Limiter, bytesPerSec int64) {
	if l == nil {
		return
	}
	if bytesPerSec <= 0 {
		l.SetLimit(rate.Inf)
		l.SetBurst(4 << 20)
		return
	}
	burst := int(bytesPerSec)
	if burst < 256<<10 {
		burst = 256 << 10
	}
	l.SetBurst(burst)
	l.SetLimit(rate.Limit(bytesPerSec))
}

// Port returns the actual listening port (useful when ListenPort is 0).
func (e *Engine) Port() int { return e.client.LocalPort() }

// Client exposes the underlying client for advanced integrations (tests, LAN peering).
func (e *Engine) Client() *torrent.Client { return e.client }

// Close shuts the torrent client down.
func (e *Engine) Close() error {
	if e.client == nil {
		return nil
	}
	errs := e.client.Close()
	// Client.Close waits for every torrent's writers to stop; only then is it
	// safe to release the per-torrent storage closers (bolt completion DBs).
	e.mu.Lock()
	closers := make([]io.Closer, 0, len(e.storages))
	for _, c := range e.storages {
		closers = append(closers, c)
	}
	e.storages = make(map[*torrent.Torrent]io.Closer)
	e.mu.Unlock()
	for _, c := range closers {
		_ = c.Close()
	}
	for _, err := range errs {
		if err != nil {
			return err
		}
	}
	return nil
}
