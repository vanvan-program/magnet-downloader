// Package store persists tasks in an embedded SQLite database (pure-Go driver,
// so it compiles for both Windows and Android without cgo).
package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	_ "modernc.org/sqlite"

	"github.com/vanvan-program/magnet-downloader/core/pkg/model"
)

// Store wraps the SQLite connection.
type Store struct {
	db *sql.DB
}

const schema = `
CREATE TABLE IF NOT EXISTS tasks (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    info_hash       TEXT NOT NULL UNIQUE,
    name            TEXT NOT NULL DEFAULT '',
    magnet          TEXT NOT NULL,
    save_path       TEXT NOT NULL,
    status          TEXT NOT NULL,
    total_size      INTEGER NOT NULL DEFAULT 0,
    downloaded      INTEGER NOT NULL DEFAULT 0,
    uploaded        INTEGER NOT NULL DEFAULT 0,
    added_at        INTEGER NOT NULL,
    completed_at    INTEGER NOT NULL DEFAULT 0,
    error_code      TEXT NOT NULL DEFAULT '',
    error_message   TEXT NOT NULL DEFAULT '',
    selected_files  TEXT NOT NULL DEFAULT '[]',
    seed_started_at INTEGER NOT NULL DEFAULT 0,
    metainfo        BLOB
);
CREATE TABLE IF NOT EXISTS task_files (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    task_id    INTEGER NOT NULL,
    file_index INTEGER NOT NULL,
    path       TEXT NOT NULL,
    size       INTEGER NOT NULL,
    priority   INTEGER NOT NULL DEFAULT 0,
    UNIQUE(task_id, file_index)
);
CREATE TABLE IF NOT EXISTS settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS piece_completion (
    info_hash   TEXT NOT NULL,
    piece_index INTEGER NOT NULL,
    complete    INTEGER NOT NULL,
    PRIMARY KEY (info_hash, piece_index)
);
`

// Open opens (and migrates) the database at path.
func Open(path string) (*Store, error) {
	dsn := fmt.Sprintf("file:%s?_pragma=busy_timeout(5000)&_pragma=journal_mode(WAL)", path)
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// modernc/sqlite is safe with one writer; keep it simple and deterministic.
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(schema); err != nil {
		_ = db.Close()
		return nil, err
	}
	return &Store{db: db}, nil
}

// Close closes the underlying database.
func (s *Store) Close() error { return s.db.Close() }

// InsertTask inserts a task and returns its new id.
func (s *Store) InsertTask(t *model.Task) (int64, error) {
	selected, _ := json.Marshal(nonNilInts(t.Selected))
	res, err := s.db.Exec(`INSERT INTO tasks
		(info_hash, name, magnet, save_path, status, total_size, downloaded, uploaded, added_at,
		 completed_at, error_code, error_message, selected_files, seed_started_at, metainfo)
		VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		t.InfoHash, t.Name, t.Magnet, t.SavePath, string(t.Status), t.TotalSize, t.Downloaded, t.Uploaded,
		t.AddedAt, t.CompletedAt, t.ErrorCode, t.ErrorMessage, string(selected), t.SeedStartedAt, t.Metainfo)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// UpdateTask persists the mutable fields of a task.
func (s *Store) UpdateTask(t *model.Task) error {
	selected, _ := json.Marshal(nonNilInts(t.Selected))
	_, err := s.db.Exec(`UPDATE tasks SET
		name=?, status=?, total_size=?, downloaded=?, uploaded=?, completed_at=?,
		error_code=?, error_message=?, selected_files=?, seed_started_at=?, metainfo=?
		WHERE id=?`,
		t.Name, string(t.Status), t.TotalSize, t.Downloaded, t.Uploaded, t.CompletedAt,
		t.ErrorCode, t.ErrorMessage, string(selected), t.SeedStartedAt, t.Metainfo, t.ID)
	return err
}

// SaveFiles replaces the file list of a task.
func (s *Store) SaveFiles(taskID int64, files []model.FileItem) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(`DELETE FROM task_files WHERE task_id=?`, taskID); err != nil {
		return err
	}
	for _, f := range files {
		prio := 0
		if f.Selected {
			prio = 1
		}
		if _, err := tx.Exec(`INSERT INTO task_files (task_id, file_index, path, size, priority) VALUES (?,?,?,?,?)`,
			taskID, f.Index, f.Path, f.Size, prio); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// ListTasks returns all tasks ordered by id, with their file lists attached.
func (s *Store) ListTasks() ([]*model.Task, error) {
	rows, err := s.db.Query(`SELECT id, info_hash, name, magnet, save_path, status, total_size,
		downloaded, uploaded, added_at, completed_at, error_code, error_message, selected_files,
		seed_started_at, metainfo FROM tasks ORDER BY id ASC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var tasks []*model.Task
	for rows.Next() {
		t := &model.Task{}
		var status, selectedJSON string
		var metainfo []byte
		if err := rows.Scan(&t.ID, &t.InfoHash, &t.Name, &t.Magnet, &t.SavePath, &status,
			&t.TotalSize, &t.Downloaded, &t.Uploaded, &t.AddedAt, &t.CompletedAt, &t.ErrorCode,
			&t.ErrorMessage, &selectedJSON, &t.SeedStartedAt, &metainfo); err != nil {
			return nil, err
		}
		t.Status = model.Status(status)
		t.Metainfo = metainfo
		_ = json.Unmarshal([]byte(selectedJSON), &t.Selected)
		t.Files = []model.FileItem{}
		tasks = append(tasks, t)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for _, t := range tasks {
		files, err := s.taskFiles(t.ID)
		if err != nil {
			return nil, err
		}
		t.Files = files
	}
	return tasks, nil
}

func (s *Store) taskFiles(taskID int64) ([]model.FileItem, error) {
	rows, err := s.db.Query(`SELECT file_index, path, size, priority FROM task_files WHERE task_id=? ORDER BY file_index ASC`, taskID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	files := []model.FileItem{}
	for rows.Next() {
		var f model.FileItem
		var prio int
		if err := rows.Scan(&f.Index, &f.Path, &f.Size, &prio); err != nil {
			return nil, err
		}
		f.Selected = prio > 0
		files = append(files, f)
	}
	return files, rows.Err()
}

// DeleteTask removes a task, its files rows, and any cached piece completion.
func (s *Store) DeleteTask(id int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	var infoHash string
	_ = tx.QueryRow(`SELECT info_hash FROM tasks WHERE id=?`, id).Scan(&infoHash)
	if _, err := tx.Exec(`DELETE FROM task_files WHERE task_id=?`, id); err != nil {
		return err
	}
	if _, err := tx.Exec(`DELETE FROM tasks WHERE id=?`, id); err != nil {
		return err
	}
	if infoHash != "" {
		if _, err := tx.Exec(`DELETE FROM piece_completion WHERE info_hash=?`, infoHash); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// GetPieceCompletion reads the persisted completion state for one piece.
func (s *Store) GetPieceCompletion(infoHash string, index int) (complete bool, ok bool, err error) {
	var v int
	err = s.db.QueryRow(`SELECT complete FROM piece_completion WHERE info_hash=? AND piece_index=?`, infoHash, index).Scan(&v)
	if errors.Is(err, sql.ErrNoRows) {
		return false, false, nil
	}
	if err != nil {
		return false, false, err
	}
	return v != 0, true, nil
}

// SetPieceCompletion persists the completion state for one piece.
func (s *Store) SetPieceCompletion(infoHash string, index int, complete bool) error {
	v := 0
	if complete {
		v = 1
	}
	_, err := s.db.Exec(`INSERT INTO piece_completion (info_hash, piece_index, complete) VALUES (?, ?, ?)
		ON CONFLICT(info_hash, piece_index) DO UPDATE SET complete=excluded.complete`, infoHash, index, v)
	return err
}

// DeletePieceCompletionKey removes the persisted completion state for one piece.
func (s *Store) DeletePieceCompletionKey(infoHash string, index int) error {
	_, err := s.db.Exec(`DELETE FROM piece_completion WHERE info_hash=? AND piece_index=?`, infoHash, index)
	return err
}

// DeletePieceCompletion removes all persisted piece completion records for an info hash.
func (s *Store) DeletePieceCompletion(infoHash string) error {
	_, err := s.db.Exec(`DELETE FROM piece_completion WHERE info_hash=?`, infoHash)
	return err
}

// SaveSetting upserts a key/value pair.
func (s *Store) SaveSetting(key, value string) error {
	_, err := s.db.Exec(`INSERT INTO settings (key, value) VALUES (?, ?)
		ON CONFLICT(key) DO UPDATE SET value=excluded.value`, key, value)
	return err
}

// GetSetting returns the value for key, or ("", false) when absent.
func (s *Store) GetSetting(key string) (string, bool, error) {
	var v string
	err := s.db.QueryRow(`SELECT value FROM settings WHERE key=?`, key).Scan(&v)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return v, true, nil
}

// Now is a small helper for tests and callers.
func Now() int64 { return time.Now().Unix() }

func nonNilInts(in []int) []int {
	if in == nil {
		return []int{}
	}
	return in
}
