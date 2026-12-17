// Package mobile exposes the core to Android through gomobile bind.
//
//	gomobile bind -target=android -androidapi 24 -o ../../app/android/app/libs/mdcore.aar \
//	  github.com/vanvan-program/magnet-downloader/core/pkg/mobile
package mobile

import "github.com/vanvan-program/magnet-downloader/core/pkg/api"

// Version reports the core version as a JSON envelope.
func Version() string { return api.CoreVersion() }

// Init starts the core. dataDir is the app-private directory for config and DB.
func Init(dataDir string) string { return api.Init(dataDir) }

// Shutdown stops the core.
func Shutdown() string { return api.Shutdown() }

// ParseMagnet validates a magnet link.
func ParseMagnet(raw string) string { return api.ParseMagnet(raw) }

// ExtractMagnet finds a magnet link inside shared text.
func ExtractMagnet(text string) string { return api.ExtractMagnet(text) }

// AddMagnet creates a task and resolves its metadata.
func AddMagnet(raw string, savePath string) string { return api.AddMagnet(raw, savePath) }

// AddTorrentFile creates a task from a base64-encoded .torrent file.
func AddTorrentFile(base64Data string, savePath string) string {
	return api.AddTorrentFile(base64Data, savePath)
}

// AddTorrentPath creates a task by reading a .torrent file from disk.
func AddTorrentPath(filePath string, savePath string) string {
	return api.AddTorrentPath(filePath, savePath)
}

// RetryTask restarts a failed or stuck-parsing task in place.
func RetryTask(id int64) string { return api.RetryTask(id) }

// ConfirmTask starts downloading the selected file indices (JSON array string).
func ConfirmTask(id int64, selectedJSON string) string { return api.ConfirmTask(id, selectedJSON) }

// UpdateSelection changes the selected files of an existing task.
func UpdateSelection(id int64, selectedJSON string) string {
	return api.UpdateSelection(id, selectedJSON)
}

// PauseTask pauses a task.
func PauseTask(id int64) string { return api.PauseTask(id) }

// ResumeTask resumes a paused task.
func ResumeTask(id int64) string { return api.ResumeTask(id) }

// RemoveTask removes a task, optionally deleting its files.
func RemoveTask(id int64, deleteFiles bool) string { return api.RemoveTask(id, deleteFiles) }

// ListTasks returns all tasks as a JSON array.
func ListTasks() string { return api.ListTasks() }

// PollEvents drains queued events.
func PollEvents() string { return api.PollEvents() }

// GetConfig returns the current configuration.
func GetConfig() string { return api.GetConfig() }

// UpdateConfig merges a partial config JSON and persists it.
func UpdateConfig(patchJSON string) string { return api.UpdateConfig(patchJSON) }

// DefaultDownloadDir reports the default download directory.
func DefaultDownloadDir() string { return api.DefaultDownloadDir() }
