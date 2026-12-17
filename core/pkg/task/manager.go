// Package task implements the shared task state machine: add magnet, resolve
// metadata, wait for file selection, download, seed, pause/resume/remove.
package task

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/anacrolix/torrent"

	"github.com/vanvan-program/magnet-downloader/core/pkg/config"
	"github.com/vanvan-program/magnet-downloader/core/pkg/engine"
	"github.com/vanvan-program/magnet-downloader/core/pkg/magnet"
	"github.com/vanvan-program/magnet-downloader/core/pkg/model"
	"github.com/vanvan-program/magnet-downloader/core/pkg/store"
)

// ErrNotFound is returned when a task id does not exist.
var ErrNotFound = errors.New("task not found")

// Manager coordinates the engine, the store and the persisted configuration.
type Manager struct {
	eng     *engine.Engine
	st      *store.Store
	cfg     config.Config
	cfgPath string

	// MetaTimeout bounds how long we wait for magnet metadata. Overridable in tests.
	MetaTimeout time.Duration

	mu     sync.Mutex
	tasks  map[int64]*runtime
	events []model.Event
	closed bool

	stopCh chan struct{}
	doneCh chan struct{}
}

type runtime struct {
	task     *model.Task
	tor      *torrent.Torrent
	lastSave time.Time
}

// New creates a manager and restores persisted tasks into the engine.
func New(eng *engine.Engine, st *store.Store, cfg config.Config, cfgPath string) (*Manager, error) {
	m := &Manager{
		eng:     eng,
		st:      st,
		cfg:     cfg,
		cfgPath: cfgPath,
		tasks:   make(map[int64]*runtime),
		stopCh:  make(chan struct{}),
		doneCh:  make(chan struct{}),
	}
	list, err := st.ListTasks()
	if err != nil {
		return nil, err
	}
	for _, t := range list {
		rt := &runtime{task: t}
		switch t.Status {
		case model.StatusDone, model.StatusError:
			// Terminal states need no live torrent.
			// Clean up stray part files from downloads finished by older builds.
			if t.Status == model.StatusDone {
				cleanupUnselectedParts(t)
			}
		case model.StatusParsing:
			// Still resolving metadata when the app last closed: re-add the
			// magnet so Start() can resume waiting for metadata instead of
			// leaving the task stuck on "fetching metadata" forever.
			if tor, err := eng.Add(engine.AddParams{
				InfoHash:    t.InfoHash,
				DisplayName: t.Name,
				Trackers:    mergeTrackers(parseTrackersFromMagnet(t.Magnet), cfg.Trackers),
				WebSeeds:    parseWebSeedsFromMagnet(t.Magnet),
				Peers:       parsePeersFromMagnet(t.Magnet),
				SavePath:    t.SavePath,
			}); err == nil {
				rt.tor = tor
			}
		case model.StatusPending, model.StatusDownloading, model.StatusSeeding, model.StatusPaused:
			if t.Status == model.StatusSeeding {
				cleanupUnselectedParts(t)
			}
			if len(t.Metainfo) > 0 {
				if tor, err := eng.Add(engine.AddParams{
					InfoHash:    t.InfoHash,
					DisplayName: t.Name,
					Trackers:    mergeTrackers(parseTrackersFromMagnet(t.Magnet), cfg.Trackers),
					WebSeeds:    parseWebSeedsFromMagnet(t.Magnet),
					Peers:       parsePeersFromMagnet(t.Magnet),
					SavePath:    t.SavePath,
					InfoBytes:   t.Metainfo,
				}); err == nil {
					rt.tor = tor
					if t.Status == model.StatusDownloading || t.Status == model.StatusSeeding {
						sel := t.Selected
						if len(sel) == 0 {
							sel = allIndices(len(t.Files))
						}
						_ = engine.SelectFiles(tor, sel)
						if t.Status == model.StatusSeeding {
							eng.StartSeeding(tor)
						} else {
							eng.StartDownload(tor)
						}
					}
				}
			}
		}
		m.tasks[t.ID] = rt
	}
	return m, nil
}

// Start launches the background sampler and resumes metadata waits for parsing tasks.
func (m *Manager) Start() {
	go m.loop()
	m.mu.Lock()
	timeout := m.metaTimeoutLocked()
	var resumes []*runtime
	for _, rt := range m.tasks {
		if rt.task.Status == model.StatusParsing && rt.tor != nil {
			resumes = append(resumes, rt)
		}
	}
	m.mu.Unlock()
	for _, rt := range resumes {
		go m.waitMetadata(rt.task.ID, rt.tor, timeout)
	}
}

// Stop terminates the background sampler and flushes latest task state to disk.
func (m *Manager) Stop() {
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return
	}
	m.closed = true
	close(m.stopCh)
	m.mu.Unlock()
	<-m.doneCh

	// Persist the latest in-memory counters so the final 0-5s of progress are not lost.
	m.mu.Lock()
	snaps := make([]*model.Task, 0, len(m.tasks))
	for _, rt := range m.tasks {
		if rt.tor != nil {
			snaps = append(snaps, rt.task.Clone())
		}
	}
	m.mu.Unlock()
	for _, t := range snaps {
		_ = m.st.UpdateTask(t)
	}
}

func (m *Manager) metaTimeoutLocked() time.Duration {
	if m.MetaTimeout > 0 {
		return m.MetaTimeout
	}
	if m.cfg.MetaTimeoutSec > 0 {
		return time.Duration(m.cfg.MetaTimeoutSec) * time.Second
	}
	return 120 * time.Second
}

func (m *Manager) loop() {
	defer close(m.doneCh)
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	for {
		select {
		case <-m.stopCh:
			return
		case <-tick.C:
			m.Tick()
		}
	}
}

// AddMagnet parses a magnet link, creates a task and starts resolving metadata.
// Adding the same info hash twice returns the existing task.
func (m *Manager) AddMagnet(raw, savePath string) (*model.Task, error) {
	info, err := magnet.Parse(raw)
	if err != nil {
		return nil, err
	}
	m.mu.Lock()
	for _, rt := range m.tasks {
		if rt.task.InfoHash == info.InfoHash {
			cp := rt.task.Clone()
			m.mu.Unlock()
			return cp, nil
		}
	}
	if strings.TrimSpace(savePath) == "" {
		savePath = m.cfg.DownloadDir
	}
	savePath = filepath.Clean(savePath)

	t := &model.Task{
		InfoHash: info.InfoHash,
		Name:     info.DisplayName,
		Magnet:   info.Canonical(),
		SavePath: savePath,
		Status:   model.StatusParsing,
		AddedAt:  time.Now().Unix(),
		Files:    []model.FileItem{},
		Selected: []int{},
	}
	id, err := m.st.InsertTask(t)
	if err != nil {
		m.mu.Unlock()
		return nil, err
	}
	t.ID = id

	tor, err := m.eng.Add(engine.AddParams{
		InfoHash:    info.InfoHash,
		DisplayName: info.DisplayName,
		Trackers:    mergeTrackers(info.Trackers, m.cfg.Trackers),
		WebSeeds:    info.WebSeeds,
		Peers:       info.Peers,
		SavePath:    savePath,
	})
	if err != nil {
		t.Status = model.StatusError
		t.ErrorCode = "ENGINE_ERROR"
		t.ErrorMessage = err.Error()
		_ = m.st.UpdateTask(t)
		m.tasks[id] = &runtime{task: t}
		m.emitLocked(model.Event{Type: "task_error", TaskID: id, Task: t.Clone()})
		m.mu.Unlock()
		return t.Clone(), nil
	}
	m.tasks[id] = &runtime{task: t, tor: tor}
	m.emitLocked(model.Event{Type: "task_added", TaskID: id, Task: t.Clone()})
	timeout := m.metaTimeoutLocked()
	cp := t.Clone()
	m.mu.Unlock()

	go m.waitMetadata(id, tor, timeout)
	return cp, nil
}

// AddTorrentFile adds a task from raw .torrent bytes. Metadata is available
// immediately, so the task lands in "pending" waiting for file selection.
func (m *Manager) AddTorrentFile(data []byte, savePath string) (*model.Task, error) {
	tf, err := magnet.ParseTorrentFile(data)
	if err != nil {
		return nil, err
	}
	m.mu.Lock()
	for _, rt := range m.tasks {
		if rt.task.InfoHash == tf.InfoHash {
			cp := rt.task.Clone()
			m.mu.Unlock()
			return cp, nil
		}
	}
	if strings.TrimSpace(savePath) == "" {
		savePath = m.cfg.DownloadDir
	}
	savePath = filepath.Clean(savePath)

	magnetURI := (&magnet.Info{InfoHash: tf.InfoHash, DisplayName: tf.DisplayName, Trackers: tf.Trackers}).Canonical()
	t := &model.Task{
		InfoHash: tf.InfoHash,
		Name:     tf.DisplayName,
		Magnet:   magnetURI,
		SavePath: savePath,
		Status:   model.StatusPending,
		AddedAt:  time.Now().Unix(),
		Files:    []model.FileItem{},
		Selected: []int{},
		Metainfo: data,
	}
	id, err := m.st.InsertTask(t)
	if err != nil {
		m.mu.Unlock()
		return nil, err
	}
	t.ID = id

	tor, err := m.eng.Add(engine.AddParams{
		InfoHash:    tf.InfoHash,
		DisplayName: tf.DisplayName,
		Trackers:    mergeTrackers(tf.Trackers, m.cfg.Trackers),
		SavePath:    savePath,
		InfoBytes:   data,
	})
	if err != nil {
		t.Status = model.StatusError
		t.ErrorCode = "ENGINE_ERROR"
		t.ErrorMessage = err.Error()
		_ = m.st.UpdateTask(t)
		m.tasks[id] = &runtime{task: t}
		m.emitLocked(model.Event{Type: "task_error", TaskID: id, Task: t.Clone()})
		m.mu.Unlock()
		return t.Clone(), nil
	}
	rt := &runtime{task: t, tor: tor}
	m.tasks[id] = rt
	m.applyMetadataLocked(rt)
	m.emitLocked(model.Event{Type: "metadata", TaskID: id, Task: rt.task.Clone()})
	cp := rt.task.Clone()
	m.mu.Unlock()
	return cp, nil
}

func (m *Manager) waitMetadata(id int64, tor *torrent.Torrent, timeout time.Duration) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	err := engine.WaitInfo(ctx, tor)

	m.mu.Lock()
	rt, ok := m.tasks[id]
	if !ok || rt.tor != tor {
		m.mu.Unlock()
		return // task was removed while waiting
	}
	if err != nil {
		rt.task.Status = model.StatusError
		rt.task.ErrorCode = "METADATA_TIMEOUT"
		rt.task.ErrorMessage = "未获取到种子元数据：可能没有可用节点、Tracker 不通，或资源已无做种"
		_ = m.st.UpdateTask(rt.task)
		// Release the idle torrent (and its storage) — retry adds a fresh one.
		rt.tor = nil
		m.emitLocked(model.Event{Type: "task_error", TaskID: id, Task: rt.task.Clone()})
		m.mu.Unlock()
		m.eng.Drop(tor)
		return
	}
	m.applyMetadataLocked(rt)
	m.emitLocked(model.Event{Type: "metadata", TaskID: id, Task: rt.task.Clone()})
	m.mu.Unlock()
}

func (m *Manager) applyMetadataLocked(rt *runtime) {
	t, tor := rt.task, rt.tor
	if name := tor.Name(); name != "" {
		t.Name = name
	}
	metas := engine.Files(tor)
	t.Files = make([]model.FileItem, 0, len(metas))
	for _, f := range metas {
		t.Files = append(t.Files, model.FileItem{
			Index:     f.Index,
			Path:      f.Path,
			Size:      f.Size,
			Selected:  false,
			Completed: f.Completed,
		})
	}
	t.TotalSize = tor.Length()
	t.Downloaded = tor.BytesCompleted()
	if t.Status != model.StatusPaused {
		// A task the user paused while metadata was still resolving stays paused.
		t.Status = model.StatusPending
	}
	t.ErrorCode = ""
	t.ErrorMessage = ""
	if b, err := engine.MetainfoBytes(tor); err == nil {
		t.Metainfo = b
	}
	_ = m.st.UpdateTask(t)
	_ = m.st.SaveFiles(t.ID, t.Files)
}

// ConfirmTask applies the user's file selection and starts downloading.
func (m *Manager) ConfirmTask(id int64, selected []int) (*model.Task, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rt, ok := m.tasks[id]
	if !ok {
		return nil, ErrNotFound
	}
	if rt.tor == nil || rt.tor.Info() == nil {
		return nil, fmt.Errorf("metadata is not ready")
	}
	if rt.task.Status != model.StatusPending {
		return nil, fmt.Errorf("task is not waiting for confirmation (status=%s)", rt.task.Status)
	}
	if len(selected) == 0 {
		return nil, fmt.Errorf("select at least one file")
	}
	uniq := make([]int, 0, len(selected))
	seen := make(map[int]bool, len(selected))
	for _, idx := range selected {
		if !seen[idx] {
			seen[idx] = true
			uniq = append(uniq, idx)
		}
	}
	sort.Ints(uniq)
	if err := engine.SelectFiles(rt.tor, uniq); err != nil {
		return nil, err
	}
	for i := range rt.task.Files {
		rt.task.Files[i].Selected = seen[i]
	}
	rt.task.Selected = uniq
	rt.task.Status = model.StatusDownloading
	rt.task.ErrorCode = ""
	rt.task.ErrorMessage = ""
	// Make sure the torrent has the current configured trackers before the
	// transfer starts (settings may have changed while it waited for confirm).
	m.eng.AddTrackers(rt.tor, m.cfg.Trackers)
	m.eng.StartDownload(rt.tor)
	_ = m.st.UpdateTask(rt.task)
	_ = m.st.SaveFiles(rt.task.ID, rt.task.Files)
	m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
	return rt.task.Clone(), nil
}

// UpdateSelection changes which files of a task are wanted. It works while the
// task is pending (same as ConfirmTask), downloading, paused, seeding, or
// finished (done): a finished task is re-opened with its saved metadata so
// additional files can be fetched without removing and re-adding the task.
func (m *Manager) UpdateSelection(id int64, selected []int) (*model.Task, error) {
	m.mu.Lock()
	rt, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return nil, ErrNotFound
	}
	switch rt.task.Status {
	case model.StatusParsing:
		m.mu.Unlock()
		return nil, fmt.Errorf("metadata is not ready")
	case model.StatusPending:
		m.mu.Unlock()
		return m.ConfirmTask(id, selected)
	}
	if len(selected) == 0 {
		m.mu.Unlock()
		return nil, fmt.Errorf("select at least one file")
	}
	uniq := make([]int, 0, len(selected))
	seen := make(map[int]bool, len(selected))
	for _, idx := range selected {
		if !seen[idx] {
			seen[idx] = true
			uniq = append(uniq, idx)
		}
	}
	sort.Ints(uniq)
	for _, idx := range uniq {
		if idx < 0 || idx >= len(rt.task.Files) {
			m.mu.Unlock()
			return nil, fmt.Errorf("file index %d out of range", idx)
		}
	}

	if rt.tor == nil {
		// Finished tasks release their live torrent; restore it from the saved
		// metadata so the user can pick more files.
		if len(rt.task.Metainfo) == 0 {
			m.mu.Unlock()
			return nil, fmt.Errorf("torrent metadata is not available")
		}
		tor, err := m.eng.Add(engine.AddParams{
			InfoHash:    rt.task.InfoHash,
			DisplayName: rt.task.Name,
			Trackers:    mergeTrackers(parseTrackersFromMagnet(rt.task.Magnet), m.cfg.Trackers),
			WebSeeds:    parseWebSeedsFromMagnet(rt.task.Magnet),
			Peers:       parsePeersFromMagnet(rt.task.Magnet),
			SavePath:    rt.task.SavePath,
			InfoBytes:   rt.task.Metainfo,
		})
		if err != nil {
			m.mu.Unlock()
			return nil, err
		}
		rt.tor = tor
	}
	if rt.tor.Info() == nil {
		m.mu.Unlock()
		return nil, fmt.Errorf("metadata is not ready")
	}
	if err := engine.SelectFiles(rt.tor, uniq); err != nil {
		m.mu.Unlock()
		return nil, err
	}
	for i := range rt.task.Files {
		rt.task.Files[i].Selected = seen[i]
	}
	rt.task.Selected = uniq
	rt.task.ErrorCode = ""
	rt.task.ErrorMessage = ""
	rt.task.CompletedAt = 0
	rt.task.Seeding = false
	wasPaused := rt.task.Status == model.StatusPaused
	if wasPaused {
		rt.task.Status = model.StatusPaused
	} else {
		rt.task.Status = model.StatusDownloading
		m.eng.AddTrackers(rt.tor, m.cfg.Trackers)
		m.eng.StartDownload(rt.tor)
	}
	// Recompute progress right away so the card reflects the new selection
	// instead of flashing the old percentage.
	files := rt.tor.Files()
	var wantedTotal, wantedDone int64
	for i := range rt.task.Files {
		if i < len(files) {
			done := files[i].BytesCompleted()
			rt.task.Files[i].Completed = done
			if rt.task.Files[i].Selected {
				wantedTotal += rt.task.Files[i].Size
				wantedDone += done
			}
		}
	}
	if wantedTotal > 0 {
		p := float64(wantedDone) / float64(wantedTotal)
		if p > 1 {
			p = 1
		}
		rt.task.Progress = p
	}
	_ = m.st.UpdateTask(rt.task)
	_ = m.st.SaveFiles(rt.task.ID, rt.task.Files)
	m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
	cp := rt.task.Clone()
	m.mu.Unlock()
	return cp, nil
}

// Pause freezes a task. Pausing a terminal task is a no-op.
func (m *Manager) Pause(id int64) (*model.Task, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rt, ok := m.tasks[id]
	if !ok {
		return nil, ErrNotFound
	}
	switch rt.task.Status {
	case model.StatusDownloading, model.StatusSeeding, model.StatusPending, model.StatusParsing:
	default:
		return rt.task.Clone(), nil
	}
	if rt.tor != nil {
		m.eng.Pause(rt.tor)
	}
	rt.task.Status = model.StatusPaused
	rt.task.Seeding = false
	_ = m.st.UpdateTask(rt.task)
	m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
	return rt.task.Clone(), nil
}

// Resume continues a paused task.
func (m *Manager) Resume(id int64) (*model.Task, error) {
	m.mu.Lock()
	rt, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return nil, ErrNotFound
	}
	if rt.task.Status != model.StatusPaused {
		cp := rt.task.Clone()
		m.mu.Unlock()
		return cp, nil
	}
	rt.task.ErrorCode = ""
	rt.task.ErrorMessage = ""
	rt.task.CompletedAt = 0

	// Case 1: no live torrent yet (e.g. paused while still parsing after a restart).
	if rt.tor == nil {
		trackers := mergeTrackers(parseTrackersFromMagnet(rt.task.Magnet), m.cfg.Trackers)
		tor, err := m.eng.Add(engine.AddParams{
			InfoHash:    rt.task.InfoHash,
			DisplayName: rt.task.Name,
			Trackers:    trackers,
			WebSeeds:    parseWebSeedsFromMagnet(rt.task.Magnet),
			Peers:       parsePeersFromMagnet(rt.task.Magnet),
			SavePath:    rt.task.SavePath,
			InfoBytes:   rt.task.Metainfo,
		})
		if err != nil {
			rt.task.Status = model.StatusError
			rt.task.ErrorCode = "ENGINE_ERROR"
			rt.task.ErrorMessage = err.Error()
			_ = m.st.UpdateTask(rt.task)
			m.mu.Unlock()
			return rt.task.Clone(), nil
		}
		rt.tor = tor
	}

	// Case 2: metadata still missing, restart the metadata wait.
	if rt.tor.Info() == nil {
		rt.task.Status = model.StatusParsing
		_ = m.st.UpdateTask(rt.task)
		m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
		timeout := m.metaTimeoutLocked()
		tor := rt.tor
		cp := rt.task.Clone()
		m.mu.Unlock()
		go m.waitMetadata(id, tor, timeout)
		return cp, nil
	}

	// Case 3: metadata is ready but the user never confirmed a file selection.
	if len(rt.task.Selected) == 0 {
		rt.task.Status = model.StatusPending
		_ = m.st.UpdateTask(rt.task)
		m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
		cp := rt.task.Clone()
		m.mu.Unlock()
		return cp, nil
	}

	// Case 4: resume the transfer with the previously confirmed selection.
	if err := engine.SelectFiles(rt.tor, rt.task.Selected); err != nil {
		m.mu.Unlock()
		return nil, err
	}
	// Pick up any trackers added in settings since the torrent was created.
	m.eng.AddTrackers(rt.tor, m.cfg.Trackers)
	rt.task.Status = model.StatusDownloading
	rt.task.Seeding = false
	m.eng.StartDownload(rt.tor)
	_ = m.st.UpdateTask(rt.task)
	m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
	cp := rt.task.Clone()
	m.mu.Unlock()
	return cp, nil
}

// Retry restarts a failed (or stuck parsing) task in place, preserving its ID,
// original save path and list ordering.
func (m *Manager) Retry(id int64) (*model.Task, error) {
	m.mu.Lock()
	rt, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return nil, ErrNotFound
	}
	if rt.task.Status != model.StatusError && rt.task.Status != model.StatusParsing {
		cp := rt.task.Clone()
		m.mu.Unlock()
		return cp, nil
	}
	oldTor := rt.tor
	rt.tor = nil
	m.mu.Unlock()

	if oldTor != nil {
		m.eng.Drop(oldTor)
	}

	m.mu.Lock()
	rt, ok = m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return nil, ErrNotFound
	}
	rt.task.ErrorCode = ""
	rt.task.ErrorMessage = ""
	rt.task.CompletedAt = 0
	tor, err := m.eng.Add(engine.AddParams{
		InfoHash:    rt.task.InfoHash,
		DisplayName: rt.task.Name,
		Trackers:    mergeTrackers(parseTrackersFromMagnet(rt.task.Magnet), m.cfg.Trackers),
		WebSeeds:    parseWebSeedsFromMagnet(rt.task.Magnet),
		Peers:       parsePeersFromMagnet(rt.task.Magnet),
		SavePath:    rt.task.SavePath,
		InfoBytes:   rt.task.Metainfo,
	})
	if err != nil {
		rt.task.Status = model.StatusError
		rt.task.ErrorCode = "ENGINE_ERROR"
		rt.task.ErrorMessage = err.Error()
		_ = m.st.UpdateTask(rt.task)
		m.emitLocked(model.Event{Type: "task_error", TaskID: id, Task: rt.task.Clone()})
		cp := rt.task.Clone()
		m.mu.Unlock()
		return cp, nil
	}
	rt.tor = tor
	if tor.Info() != nil {
		m.applyMetadataLocked(rt)
		m.emitLocked(model.Event{Type: "metadata", TaskID: id, Task: rt.task.Clone()})
		cp := rt.task.Clone()
		m.mu.Unlock()
		return cp, nil
	}
	rt.task.Status = model.StatusParsing
	_ = m.st.UpdateTask(rt.task)
	m.emitLocked(model.Event{Type: "task_updated", TaskID: id, Task: rt.task.Clone()})
	timeout := m.metaTimeoutLocked()
	cp := rt.task.Clone()
	m.mu.Unlock()

	go m.waitMetadata(id, tor, timeout)
	return cp, nil
}

// Remove deletes a task, optionally removing its downloaded files.
func (m *Manager) Remove(id int64, deleteFiles bool) error {
	m.mu.Lock()
	rt, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return ErrNotFound
	}
	delete(m.tasks, id)
	taskCopy := rt.task.Clone()
	tor := rt.tor
	m.emitLocked(model.Event{Type: "task_removed", TaskID: id})
	m.mu.Unlock()

	if tor != nil {
		m.eng.Drop(tor)
	}
	if err := m.st.DeleteTask(id); err != nil {
		return err
	}
	if deleteFiles {
		deleteTaskFiles(taskCopy)
	}
	return nil
}

// cleanupUnselectedParts removes leftover files belonging to files the user did
// not select. Pieces that straddle a file boundary make the storage layer write
// the unselected neighbour too (either as "<name>.part" from older versions or,
// with direct writes, as a truncated "<name>"), which makes them look like
// finished downloads in a file manager. A full-size unselected file is kept:
// it may be data the user already had.
func cleanupUnselectedParts(t *model.Task) {
	if t == nil || len(t.Files) == 0 {
		return
	}
	for i := range t.Files {
		f := t.Files[i]
		if f.Selected {
			continue
		}
		path := taskFilePath(t, f)
		_ = os.Remove(path + ".part")
		// A boundary piece can write the tail of an unselected neighbour,
		// extending it to its full length with zeroes. Only a file whose
		// completed bytes cover its full size is real data worth keeping.
		if f.Completed < f.Size {
			if info, err := os.Stat(path); err == nil && !info.IsDir() {
				_ = os.Remove(path)
			}
		}
	}
}

// taskFilePath returns the on-disk path of a torrent file. anacrolix stores
// multi-file torrents under "<savePath>/<torrentName>/<relative path>" and
// single-file torrents directly under "<savePath>/<fileName>".
func taskFilePath(t *model.Task, f model.FileItem) string {
	if len(t.Files) == 1 && f.Path == t.Name {
		return filepath.Join(t.SavePath, filepath.FromSlash(f.Path))
	}
	return filepath.Join(t.SavePath, t.Name, filepath.FromSlash(f.Path))
}

func deleteTaskFiles(t *model.Task) {
	if t.Name == "" || t.SavePath == "" {
		return
	}
	base := filepath.Clean(t.SavePath)
	target := filepath.Clean(filepath.Join(base, t.Name))
	rel, err := filepath.Rel(base, target)
	if err != nil || rel == "." || strings.HasPrefix(rel, "..") {
		return
	}
	_ = os.RemoveAll(target)
}

// Tick samples active tasks once. It is called by the background loop and by tests.
func (m *Manager) Tick() {
	now := time.Now()
	var toDrop []*torrent.Torrent
	var toCleanup []*model.Task
	var toSave []*model.Task

	m.mu.Lock()
	for _, rt := range m.tasks {
		t, tor := rt.task, rt.tor
		if tor == nil || tor.Info() == nil {
			continue
		}
		changed := false
		forceSave := false

		// Completion is measured over the selected files only.
		files := tor.Files()
		var wantedTotal, wantedDone int64
		for i := range t.Files {
			if i >= len(files) {
				break
			}
			done := files[i].BytesCompleted()
			if t.Files[i].Completed != done {
				t.Files[i].Completed = done
				changed = true
			}
			if t.Files[i].Selected {
				wantedTotal += t.Files[i].Size
				wantedDone += done
			}
		}

		st := m.eng.Sample(tor)
		if t.TotalSize != st.TotalSize {
			t.TotalSize = st.TotalSize
			changed = true
		}
		if t.Downloaded != st.Downloaded {
			t.Downloaded = st.Downloaded
			changed = true
		}
		if t.Uploaded != st.Uploaded {
			t.Uploaded = st.Uploaded
			changed = true
		}
		t.DownloadRate = st.DownloadRate
		t.UploadRate = st.UploadRate
		if t.Peers != st.Peers {
			t.Peers = st.Peers
			changed = true
		}
		if t.Seeders != st.Seeders {
			t.Seeders = st.Seeders
			changed = true
		}
		if wantedTotal > 0 {
			p := float64(wantedDone) / float64(wantedTotal)
			if p > 1 {
				p = 1
			}
			if t.Progress != p {
				t.Progress = p
				changed = true
			}
		}

		switch t.Status {
		case model.StatusDownloading:
			if wantedTotal > 0 && wantedDone >= wantedTotal {
				dropTor, cleanupSnap := m.finishDownloadLocked(rt, now)
				if dropTor != nil {
					toDrop = append(toDrop, dropTor)
				}
				if cleanupSnap != nil {
					toCleanup = append(toCleanup, cleanupSnap)
				}
				changed = true
				forceSave = true
			}
		case model.StatusSeeding:
			if m.seedLimitReachedLocked(t, now) {
				m.eng.StopUpload(tor)
				t.Status = model.StatusDone
				t.Seeding = false
				t.CompletedAt = now.Unix()
				t.DownloadRate = 0
				t.UploadRate = 0
				rt.tor = nil
				toDrop = append(toDrop, tor)
				changed = true
				forceSave = true
				m.emitLocked(model.Event{Type: "task_updated", TaskID: t.ID, Task: t.Clone()})
			}
		}

		if forceSave || (changed && now.Sub(rt.lastSave) >= 5*time.Second) {
			rt.lastSave = now
			toSave = append(toSave, t.Clone())
		}
	}
	m.mu.Unlock()

	// Perform blocking engine teardown, file cleanup and DB writes outside m.mu
	// so UI polling and user commands never stall behind a torrent Drop.
	for _, tor := range toDrop {
		m.eng.Drop(tor)
	}
	for _, snap := range toCleanup {
		cleanupUnselectedParts(snap)
	}
	for _, snap := range toSave {
		_ = m.st.UpdateTask(snap)
	}
}

func (m *Manager) finishDownloadLocked(rt *runtime, now time.Time) (dropTor *torrent.Torrent, cleanupSnap *model.Task) {
	t, tor := rt.task, rt.tor
	t.Progress = 1
	if m.cfg.SeedRatioLimit > 0 || m.cfg.SeedTimeLimitMin > 0 {
		// Files are written straight to their final names, but pieces shared
		// with unselected neighbours can still create truncated neighbour files,
		// so drop those once the selected files are done. Close cached writers
		// first: on Windows an open handle would make the delete fail.
		_ = tor.CloseWriters()
		cleanupSnap = t.Clone()
		t.Status = model.StatusSeeding
		t.Seeding = true
		t.SeedStartedAt = now.Unix()
		m.eng.StartSeeding(tor)
	} else {
		t.Status = model.StatusDone
		t.Seeding = false
		t.CompletedAt = now.Unix()
		// No live torrent remains after completion, so clear the rates instead
		// of freezing the last measured speed on the finished card.
		t.DownloadRate = 0
		t.UploadRate = 0
		m.eng.StopUpload(tor)
		// Release the torrent and its storage (file writers, completion DB)
		// before cleaning up stray part files: on Windows an open writer would
		// make the delete fail, and a finished task no longer needs the client.
		rt.tor = nil
		dropTor = tor
		cleanupSnap = t.Clone()
	}
	m.emitLocked(model.Event{Type: "task_updated", TaskID: t.ID, Task: t.Clone()})
	return dropTor, cleanupSnap
}

func (m *Manager) seedLimitReachedLocked(t *model.Task, now time.Time) bool {
	if m.cfg.SeedRatioLimit > 0 && t.Downloaded > 0 {
		if float64(t.Uploaded)/float64(t.Downloaded) >= m.cfg.SeedRatioLimit {
			return true
		}
	}
	if m.cfg.SeedTimeLimitMin > 0 && t.SeedStartedAt > 0 {
		if now.Unix()-t.SeedStartedAt >= int64(m.cfg.SeedTimeLimitMin)*60 {
			return true
		}
	}
	return false
}

// Snapshot returns a consistent copy of all tasks ordered by id.
func (m *Manager) Snapshot() []model.Task {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]model.Task, 0, len(m.tasks))
	for _, rt := range m.tasks {
		out = append(out, *rt.task.Clone())
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}

// Torrent exposes the live torrent handle of a task (nil when not loaded).
// Intended for tests and advanced integrations such as adding LAN peers.
func (m *Manager) Torrent(id int64) *torrent.Torrent {
	m.mu.Lock()
	defer m.mu.Unlock()
	if rt, ok := m.tasks[id]; ok {
		return rt.tor
	}
	return nil
}

// Get returns a copy of one task.
func (m *Manager) Get(id int64) (*model.Task, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rt, ok := m.tasks[id]
	if !ok {
		return nil, ErrNotFound
	}
	return rt.task.Clone(), nil
}

// PollEvents drains queued events for the UI.
func (m *Manager) PollEvents() []model.Event {
	m.mu.Lock()
	defer m.mu.Unlock()
	evs := m.events
	m.events = nil
	return evs
}

// Config returns the active configuration.
func (m *Manager) Config() config.Config {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.cfg
}

// UpdateConfig applies and persists new configuration.
func (m *Manager) UpdateConfig(c config.Config) error {
	c.Normalize()
	m.mu.Lock()
	if strings.TrimSpace(c.DownloadDir) == "" {
		// Never accept an empty folder: it would resolve to the process CWD.
		c.DownloadDir = m.cfg.DownloadDir
	}
	c.DownloadDir = filepath.Clean(c.DownloadDir)
	m.mu.Unlock()
	if err := os.MkdirAll(c.DownloadDir, 0o755); err != nil {
		return fmt.Errorf("download folder is not usable: %w", err)
	}
	m.mu.Lock()
	added := diffTrackers(m.cfg.Trackers, c.Trackers)
	m.cfg = c
	var live []*torrent.Torrent
	if len(added) > 0 {
		for _, rt := range m.tasks {
			if rt.tor != nil {
				live = append(live, rt.tor)
			}
		}
	}
	m.mu.Unlock()
	m.eng.ApplyLimits(c.DownloadRateLimit, c.UploadRateLimit)
	// Apply newly configured trackers to running torrents immediately instead
	// of waiting for a remove/re-add.
	for _, tor := range live {
		m.eng.AddTrackers(tor, added)
	}
	if m.cfgPath != "" {
		return config.Save(m.cfgPath, c)
	}
	return nil
}

// diffTrackers returns the entries in next that are not present in prev.
func diffTrackers(prev, next []string) []string {
	seen := make(map[string]struct{}, len(prev))
	for _, tr := range prev {
		seen[tr] = struct{}{}
	}
	var out []string
	for _, tr := range next {
		if _, ok := seen[tr]; !ok {
			out = append(out, tr)
		}
	}
	return out
}

func (m *Manager) emitLocked(ev model.Event) {
	m.events = append(m.events, ev)
	if len(m.events) > 200 {
		m.events = m.events[len(m.events)-200:]
	}
}

func mergeTrackers(a, b []string) []string {
	seen := make(map[string]struct{}, len(a)+len(b))
	out := make([]string, 0, len(a)+len(b))
	for _, list := range [][]string{a, b} {
		for _, tr := range list {
			tr = strings.TrimSpace(tr)
			if tr == "" {
				continue
			}
			if _, ok := seen[tr]; ok {
				continue
			}
			seen[tr] = struct{}{}
			out = append(out, tr)
		}
	}
	return out
}

func parseTrackersFromMagnet(raw string) []string {
	if info, err := magnet.Parse(raw); err == nil {
		return info.Trackers
	}
	return nil
}

func parsePeersFromMagnet(raw string) []string {
	if info, err := magnet.Parse(raw); err == nil {
		return info.Peers
	}
	return nil
}

func parseWebSeedsFromMagnet(raw string) []string {
	if info, err := magnet.Parse(raw); err == nil {
		return info.WebSeeds
	}
	return nil
}

func allIndices(n int) []int {
	out := make([]int, n)
	for i := range out {
		out[i] = i
	}
	return out
}
