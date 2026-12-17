// Package api is the JSON-in/JSON-out facade shared by the Windows DLL and the
// Android (gomobile) bindings. Every exported function returns a JSON envelope:
//
//	{"ok":true,"data":...}  or  {"ok":false,"error":{"code":"...","message":"..."}}
package api

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"sync"

	"github.com/vanvan-program/magnet-downloader/core/pkg/config"
	"github.com/vanvan-program/magnet-downloader/core/pkg/engine"
	"github.com/vanvan-program/magnet-downloader/core/pkg/magnet"
	"github.com/vanvan-program/magnet-downloader/core/pkg/store"
	"github.com/vanvan-program/magnet-downloader/core/pkg/task"
)

// Version is the core version reported to clients. Overridable via -ldflags.
var Version = "1.0.0"

const maxTorrentFileBytes = 50 << 20 // 50 MiB safety cap for .torrent files

type app struct {
	dataDir string
	cfgPath string
	st      *store.Store
	eng     *engine.Engine
	mgr     *task.Manager
}

var (
	globalMu sync.Mutex
	global   *app
)

type apiError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

type envelope struct {
	OK    bool      `json:"ok"`
	Data  any       `json:"data,omitempty"`
	Error *apiError `json:"error,omitempty"`
}

func ok(data any) string {
	b, _ := json.Marshal(envelope{OK: true, Data: data})
	return string(b)
}

func fail(code, message string) string {
	b, _ := json.Marshal(envelope{OK: false, Error: &apiError{Code: code, Message: message}})
	return string(b)
}

func failErr(err error) string {
	var pe *magnet.ParseError
	if errors.As(err, &pe) {
		return fail(string(pe.Code), pe.Detail)
	}
	if errors.Is(err, task.ErrNotFound) {
		return fail("NOT_FOUND", err.Error())
	}
	return fail("ERROR", err.Error())
}

func current() (*app, string) {
	globalMu.Lock()
	defer globalMu.Unlock()
	if global == nil {
		return nil, fail("NOT_INITIALIZED", "core is not initialized; call Init(dataDir) first")
	}
	return global, ""
}

// Init starts the core with dataDir as its private storage directory.
func Init(dataDir string) string {
	globalMu.Lock()
	defer globalMu.Unlock()
	if global != nil {
		return ok(map[string]any{"alreadyInitialized": true, "version": Version})
	}
	if dataDir == "" {
		return fail("INVALID_ARGUMENT", "dataDir is required")
	}
	abs, err := filepath.Abs(dataDir)
	if err != nil {
		return fail("IO_ERROR", err.Error())
	}
	if err := os.MkdirAll(abs, 0o755); err != nil {
		return fail("IO_ERROR", err.Error())
	}
	cfgPath := filepath.Join(abs, "config.json")
	cfg, err := config.Load(cfgPath, filepath.Join(abs, "downloads"))
	if err != nil {
		return fail("CONFIG_ERROR", err.Error())
	}
	if err := os.MkdirAll(cfg.DownloadDir, 0o755); err != nil {
		// A saved download folder may be gone (removed USB drive, uninstalled
		// cloud folder, permission change). Fall back to the default folder
		// instead of failing startup and locking the user out of settings.
		fallback := filepath.Join(abs, "downloads")
		if err2 := os.MkdirAll(fallback, 0o755); err2 != nil {
			return fail("IO_ERROR", err.Error())
		}
		cfg.DownloadDir = fallback
		_ = config.Save(cfgPath, cfg)
	}
	st, err := store.Open(filepath.Join(abs, "tasks.db"))
	if err != nil {
		return fail("STORE_ERROR", err.Error())
	}
	eng, err := engine.Open(cfg, abs)
	if err != nil {
		_ = st.Close()
		return fail("ENGINE_ERROR", err.Error())
	}
	eng.SetPieceCompletion(engine.FuncPieceCompletion{
		GetFunc:    st.GetPieceCompletion,
		SetFunc:    st.SetPieceCompletion,
		DeleteFunc: st.DeletePieceCompletionKey,
	})
	mgr, err := task.New(eng, st, cfg, cfgPath)
	if err != nil {
		_ = eng.Close()
		_ = st.Close()
		return fail("ENGINE_ERROR", err.Error())
	}
	mgr.Start()
	global = &app{dataDir: abs, cfgPath: cfgPath, st: st, eng: eng, mgr: mgr}
	return ok(map[string]any{
		"version":     Version,
		"downloadDir": cfg.DownloadDir,
		"listenPort":  eng.Port(),
		"platform":    runtime.GOOS,
	})
}

// Shutdown stops the core and releases all resources.
func Shutdown() string {
	globalMu.Lock()
	defer globalMu.Unlock()
	if global == nil {
		return ok(nil)
	}
	a := global
	global = nil
	a.mgr.Stop()
	_ = a.eng.Close()
	_ = a.st.Close()
	return ok(nil)
}

// CoreVersion reports the core version.
func CoreVersion() string {
	return ok(map[string]any{"version": Version, "platform": runtime.GOOS})
}

// ParseMagnet validates a magnet link and returns its normalized form.
func ParseMagnet(raw string) string {
	info, err := magnet.Parse(raw)
	if err != nil {
		return failErr(err)
	}
	return ok(info)
}

// ExtractMagnet finds the first magnet link inside arbitrary shared text.
func ExtractMagnet(text string) string {
	info, err := magnet.ExtractFromText(text)
	if err != nil {
		return failErr(err)
	}
	return ok(info)
}

// AddMagnet creates a task and starts resolving its metadata.
func AddMagnet(raw, savePath string) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	t, err := a.mgr.AddMagnet(raw, savePath)
	if err != nil {
		// Users often paste a whole chat message / share text containing a
		// magnet link; fall back to extracting the link before giving up.
		if _, isParse := err.(*magnet.ParseError); isParse {
			if info, exErr := magnet.ExtractFromText(raw); exErr == nil {
				t, err = a.mgr.AddMagnet(info.Raw, savePath)
			}
		}
	}
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// AddTorrentFile adds a task from a base64-encoded .torrent file.
func AddTorrentFile(base64Data, savePath string) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	data, err := base64.StdEncoding.DecodeString(base64Data)
	if err != nil {
		return fail("INVALID_ARGUMENT", "torrent data must be base64 encoded")
	}
	if len(data) > maxTorrentFileBytes {
		return fail("INVALID_TORRENT", "torrent file exceeds 50 MB limit")
	}
	t, err := a.mgr.AddTorrentFile(data, savePath)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// AddTorrentPath adds a task by reading a .torrent file directly from disk,
// avoiding base64 inflation and mobile Binder IPC size limits.
func AddTorrentPath(filePath, savePath string) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	if filePath == "" {
		return fail("INVALID_ARGUMENT", "filePath is required")
	}
	info, err := os.Stat(filePath)
	if err != nil {
		return fail("IO_ERROR", err.Error())
	}
	if info.Size() > maxTorrentFileBytes {
		return fail("INVALID_TORRENT", "torrent file exceeds 50 MB limit")
	}
	data, err := os.ReadFile(filePath)
	if err != nil {
		return fail("IO_ERROR", err.Error())
	}
	t, err := a.mgr.AddTorrentFile(data, savePath)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// RetryTask restarts a failed or stuck-parsing task in place.
func RetryTask(id int64) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	t, err := a.mgr.Retry(id)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// ConfirmTask starts downloading the chosen file indices (JSON array, e.g. "[0,2]").
func ConfirmTask(id int64, selectedJSON string) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	var selected []int
	if selectedJSON != "" {
		if err := json.Unmarshal([]byte(selectedJSON), &selected); err != nil {
			return fail("INVALID_ARGUMENT", "selected must be a JSON array of file indices")
		}
	}
	t, err := a.mgr.ConfirmTask(id, selected)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// UpdateSelection changes the selected files of an existing task (works while
// downloading, paused, seeding, or after completion).
func UpdateSelection(id int64, selectedJSON string) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	var selected []int
	if selectedJSON != "" {
		if err := json.Unmarshal([]byte(selectedJSON), &selected); err != nil {
			return fail("INVALID_ARGUMENT", "selected must be a JSON array of file indices")
		}
	}
	t, err := a.mgr.UpdateSelection(id, selected)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// PauseTask pauses a running task.
func PauseTask(id int64) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	t, err := a.mgr.Pause(id)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// ResumeTask resumes a paused task.
func ResumeTask(id int64) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	t, err := a.mgr.Resume(id)
	if err != nil {
		return failErr(err)
	}
	return ok(t)
}

// RemoveTask removes a task; deleteFiles also deletes the downloaded payload.
func RemoveTask(id int64, deleteFiles bool) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	if err := a.mgr.Remove(id, deleteFiles); err != nil {
		return failErr(err)
	}
	return ok(nil)
}

// ListTasks returns all tasks as a JSON array.
func ListTasks() string {
	a, bad := current()
	if a == nil {
		return bad
	}
	return ok(a.mgr.Snapshot())
}

// PollEvents drains queued core events.
func PollEvents() string {
	a, bad := current()
	if a == nil {
		return bad
	}
	return ok(a.mgr.PollEvents())
}

// GetConfig returns the current configuration.
func GetConfig() string {
	a, bad := current()
	if a == nil {
		return bad
	}
	return ok(a.mgr.Config())
}

// UpdateConfig merges a partial JSON config into the current one and persists it.
func UpdateConfig(patchJSON string) string {
	a, bad := current()
	if a == nil {
		return bad
	}
	cfg := a.mgr.Config()
	if err := json.Unmarshal([]byte(patchJSON), &cfg); err != nil {
		return fail("INVALID_ARGUMENT", "invalid config JSON: "+err.Error())
	}
	if err := a.mgr.UpdateConfig(cfg); err != nil {
		return fail("CONFIG_ERROR", err.Error())
	}
	return ok(a.mgr.Config())
}

// DefaultDownloadDir reports where new tasks are saved by default.
func DefaultDownloadDir() string {
	a, bad := current()
	if a == nil {
		return bad
	}
	return ok(map[string]any{"downloadDir": a.mgr.Config().DownloadDir})
}
