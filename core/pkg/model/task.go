// Package model defines the shared data structures used by the download core.
package model

// Status is the lifecycle state of a download task.
type Status string

const (
	StatusParsing     Status = "parsing"     // resolving magnet metadata (DHT/Tracker)
	StatusPending     Status = "pending"     // metadata ready, waiting for the user to pick files
	StatusDownloading Status = "downloading" // downloading selected files
	StatusSeeding     Status = "seeding"     // download complete, uploading
	StatusPaused      Status = "paused"      // paused by the user
	StatusDone        Status = "done"        // finished and seeding stopped
	StatusError       Status = "error"       // failed (see ErrorCode)
)

// FileItem describes a single file inside a torrent.
type FileItem struct {
	Index     int    `json:"index"`
	Path      string `json:"path"`
	Size      int64  `json:"size"`
	Selected  bool   `json:"selected"`
	Completed int64  `json:"completed"`
}

// Task is the persisted state of one magnet download.
type Task struct {
	ID            int64      `json:"id"`
	InfoHash      string     `json:"infoHash"`
	Name          string     `json:"name"`
	Magnet        string     `json:"magnet"`
	SavePath      string     `json:"savePath"`
	Status        Status     `json:"status"`
	TotalSize     int64      `json:"totalSize"`
	Downloaded    int64      `json:"downloaded"`
	Uploaded      int64      `json:"uploaded"`
	DownloadRate  int64      `json:"downloadRate"`
	UploadRate    int64      `json:"uploadRate"`
	Peers         int        `json:"peers"`
	Seeders       int        `json:"seeders"`
	Progress      float64    `json:"progress"`
	AddedAt       int64      `json:"addedAt"`
	CompletedAt   int64      `json:"completedAt,omitempty"`
	ErrorCode     string     `json:"errorCode,omitempty"`
	ErrorMessage  string     `json:"errorMessage,omitempty"`
	Files         []FileItem `json:"files"`
	Selected      []int      `json:"selected"`
	Seeding       bool       `json:"seeding"`
	Metainfo      []byte     `json:"-"`
	SeedStartedAt int64      `json:"-"`
}

// Event is a lightweight notification pushed from the core to the UI.
type Event struct {
	Type    string `json:"type"` // task_added | metadata | task_updated | task_removed | task_error
	TaskID  int64  `json:"taskId,omitempty"`
	Task    *Task  `json:"task,omitempty"`
	Message string `json:"message,omitempty"`
}

// Clone returns a deep copy safe to hand to other goroutines.
func (t *Task) Clone() *Task {
	if t == nil {
		return nil
	}
	c := *t
	c.Files = make([]FileItem, len(t.Files))
	copy(c.Files, t.Files)
	c.Selected = make([]int, len(t.Selected))
	copy(c.Selected, t.Selected)
	c.Metainfo = append([]byte(nil), t.Metainfo...)
	return &c
}
