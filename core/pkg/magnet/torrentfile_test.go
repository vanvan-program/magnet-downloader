package magnet

import (
	"crypto/sha1"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"
)

func buildTestTorrent(t *testing.T) ([]byte, string, int64) {
	t.Helper()
	dir := t.TempDir()
	payload := make([]byte, 256*1024+17)
	for i := range payload {
		payload[i] = byte(i * 7)
	}
	file := filepath.Join(dir, "sample.bin")
	if err := os.WriteFile(file, payload, 0o644); err != nil {
		t.Fatal(err)
	}
	info := metainfo.Info{PieceLength: 32 * 1024}
	if err := info.BuildFromFilePath(file); err != nil {
		t.Fatal(err)
	}
	infoBytes, err := bencode.Marshal(info)
	if err != nil {
		t.Fatal(err)
	}
	mi := metainfo.MetaInfo{
		InfoBytes:    infoBytes,
		Announce:     "udp://tracker.example:1337/announce",
		AnnounceList: metainfo.AnnounceList{{"udp://tracker.example:1337/announce"}, {"http://tracker2.example/announce"}},
	}
	var buf = new(bytesBuffer)
	if err := mi.Write(buf); err != nil {
		t.Fatal(err)
	}
	wantHash := mi.HashInfoBytes().HexString()
	if wantHash != hexOf(sha1.Sum(infoBytes)) {
		t.Fatalf("hash mismatch: %s", wantHash)
	}
	return buf.Bytes(), wantHash, int64(len(payload))
}

// bytesBuffer is a tiny io.Writer around a byte slice (avoids importing bytes twice in the test signature).
type bytesBuffer struct{ b []byte }

func (w *bytesBuffer) Write(p []byte) (int, error) { w.b = append(w.b, p...); return len(p), nil }
func (w *bytesBuffer) Bytes() []byte               { return w.b }

func hexOf(sum [20]byte) string {
	const digits = "0123456789abcdef"
	out := make([]byte, 40)
	for i, v := range sum {
		out[i*2] = digits[v>>4]
		out[i*2+1] = digits[v&0x0f]
	}
	return string(out)
}

func TestParseTorrentFile(t *testing.T) {
	data, wantHash, wantLen := buildTestTorrent(t)
	tf, err := ParseTorrentFile(data)
	if err != nil {
		t.Fatalf("ParseTorrentFile: %v", err)
	}
	if tf.InfoHash != wantHash {
		t.Fatalf("info hash = %q, want %q", tf.InfoHash, wantHash)
	}
	if tf.DisplayName != "sample.bin" {
		t.Fatalf("display name = %q", tf.DisplayName)
	}
	if tf.TotalLength != wantLen {
		t.Fatalf("total length = %d, want %d", tf.TotalLength, wantLen)
	}
	if tf.FileCount != 1 {
		t.Fatalf("file count = %d, want 1", tf.FileCount)
	}
	if len(tf.Trackers) != 2 {
		t.Fatalf("trackers = %v, want 2", tf.Trackers)
	}
	if len(tf.Raw) != len(data) {
		t.Fatalf("raw bytes not preserved")
	}
}

func TestParseTorrentFileErrors(t *testing.T) {
	if _, err := ParseTorrentFile(nil); err == nil {
		t.Fatal("expected error for empty input")
	} else {
		var pe *ParseError
		if !errors.As(err, &pe) || pe.Code != CodeEmptyInput {
			t.Fatalf("expected EMPTY_INPUT, got %v", err)
		}
	}
	if _, err := ParseTorrentFile([]byte("this is definitely not bencode")); err == nil {
		t.Fatal("expected error for invalid torrent")
	} else {
		var pe *ParseError
		if !errors.As(err, &pe) || pe.Code != CodeInvalidTorrent {
			t.Fatalf("expected INVALID_TORRENT, got %v", err)
		}
	}
}
