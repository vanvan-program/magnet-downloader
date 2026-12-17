package store

import (
	"path/filepath"
	"testing"

	"github.com/vanvan-program/magnet-downloader/core/pkg/model"
)

func TestTaskLifecycle(t *testing.T) {
	dir := t.TempDir()
	st, err := Open(filepath.Join(dir, "tasks.db"))
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer st.Close()

	task := &model.Task{
		InfoHash: "0123456789abcdef0123456789abcdef01234567",
		Name:     "demo.bin",
		Magnet:   "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567",
		SavePath: filepath.Join(dir, "downloads"),
		Status:   model.StatusParsing,
		AddedAt:  Now(),
		Files:    []model.FileItem{},
		Selected: []int{},
	}
	id, err := st.InsertTask(task)
	if err != nil {
		t.Fatalf("InsertTask: %v", err)
	}
	if id == 0 {
		t.Fatal("expected non-zero id")
	}
	task.ID = id

	// Duplicate info hash must be rejected by the UNIQUE constraint.
	if _, err := st.InsertTask(task); err == nil {
		t.Fatal("expected unique constraint error for duplicate info hash")
	}

	task.Name = "renamed.bin"
	task.Status = model.StatusDownloading
	task.Downloaded = 1024
	task.Selected = []int{0, 1}
	task.Metainfo = []byte("fake-torrent-bytes")
	if err := st.UpdateTask(task); err != nil {
		t.Fatalf("UpdateTask: %v", err)
	}
	files := []model.FileItem{
		{Index: 0, Path: "a.bin", Size: 512, Selected: true},
		{Index: 1, Path: "b.bin", Size: 512, Selected: true},
	}
	if err := st.SaveFiles(id, files); err != nil {
		t.Fatalf("SaveFiles: %v", err)
	}

	list, err := st.ListTasks()
	if err != nil {
		t.Fatalf("ListTasks: %v", err)
	}
	if len(list) != 1 {
		t.Fatalf("expected 1 task, got %d", len(list))
	}
	got := list[0]
	if got.Name != "renamed.bin" || got.Status != model.StatusDownloading || got.Downloaded != 1024 {
		t.Fatalf("unexpected task after update: %+v", got)
	}
	if len(got.Selected) != 2 || got.Selected[1] != 1 {
		t.Fatalf("selected = %v", got.Selected)
	}
	if string(got.Metainfo) != "fake-torrent-bytes" {
		t.Fatalf("metainfo not persisted: %q", got.Metainfo)
	}
	if len(got.Files) != 2 || !got.Files[0].Selected || got.Files[1].Path != "b.bin" {
		t.Fatalf("files = %+v", got.Files)
	}

	if err := st.DeleteTask(id); err != nil {
		t.Fatalf("DeleteTask: %v", err)
	}
	list, err = st.ListTasks()
	if err != nil {
		t.Fatalf("ListTasks after delete: %v", err)
	}
	if len(list) != 0 {
		t.Fatalf("expected 0 tasks after delete, got %d", len(list))
	}
}

func TestSettings(t *testing.T) {
	st, err := Open(filepath.Join(t.TempDir(), "tasks.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	if _, found, err := st.GetSetting("theme"); err != nil || found {
		t.Fatalf("expected missing setting, got found=%v err=%v", found, err)
	}
	if err := st.SaveSetting("theme", "dark"); err != nil {
		t.Fatal(err)
	}
	if err := st.SaveSetting("theme", "light"); err != nil {
		t.Fatal(err)
	}
	v, found, err := st.GetSetting("theme")
	if err != nil || !found || v != "light" {
		t.Fatalf("got v=%q found=%v err=%v", v, found, err)
	}
}

func TestPieceCompletionPersistenceAndCleanup(t *testing.T) {
	dir := t.TempDir()
	st, err := Open(filepath.Join(dir, "tasks.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	hash := "fedcba9876543210fedcba9876543210fedcba98"
	id, err := st.InsertTask(&model.Task{
		InfoHash: hash,
		Name:     "pieces.bin",
		Magnet:   "magnet:?xt=urn:btih:" + hash,
		SavePath: filepath.Join(dir, "downloads"),
		Status:   model.StatusDownloading,
		AddedAt:  Now(),
		Files:    []model.FileItem{},
		Selected: []int{},
	})
	if err != nil {
		t.Fatal(err)
	}

	if _, ok, err := st.GetPieceCompletion(hash, 0); err != nil || ok {
		t.Fatalf("expected absent piece completion, got ok=%v err=%v", ok, err)
	}
	if err := st.SetPieceCompletion(hash, 0, true); err != nil {
		t.Fatal(err)
	}
	if complete, ok, err := st.GetPieceCompletion(hash, 0); err != nil || !ok || !complete {
		t.Fatalf("expected complete=true ok=true, got complete=%v ok=%v err=%v", complete, ok, err)
	}

	// Deleting the task must also purge its piece completion records.
	if err := st.DeleteTask(id); err != nil {
		t.Fatal(err)
	}
	if _, ok, err := st.GetPieceCompletion(hash, 0); err != nil || ok {
		t.Fatalf("expected piece completion purged on DeleteTask, got ok=%v err=%v", ok, err)
	}
}
