package magnet

import (
	"bytes"

	"github.com/anacrolix/torrent/metainfo"
)

// TorrentFile is the normalized form of a .torrent file.
type TorrentFile struct {
	InfoHash    string   `json:"infoHash"` // 40-char lowercase hex
	DisplayName string   `json:"displayName"`
	Trackers    []string `json:"trackers,omitempty"`
	TotalLength int64    `json:"totalLength"`
	FileCount   int      `json:"fileCount"`
	Raw         []byte   `json:"-"`
}

// ParseTorrentFile validates raw .torrent bytes (bencoded metainfo).
func ParseTorrentFile(data []byte) (*TorrentFile, error) {
	if len(data) == 0 {
		return nil, &ParseError{Code: CodeEmptyInput, Detail: "torrent file is empty"}
	}
	mi, err := metainfo.Load(bytes.NewReader(data))
	if err != nil {
		return nil, &ParseError{Code: CodeInvalidTorrent, Detail: "not a valid .torrent file: " + err.Error()}
	}
	info, err := mi.UnmarshalInfo()
	if err != nil {
		return nil, &ParseError{Code: CodeInvalidTorrent, Detail: "invalid torrent info: " + err.Error()}
	}
	var trackers []string
	for _, tier := range mi.UpvertedAnnounceList() {
		trackers = append(trackers, tier...)
	}
	if len(trackers) == 0 && mi.Announce != "" {
		trackers = append(trackers, mi.Announce)
	}
	return &TorrentFile{
		InfoHash:    mi.HashInfoBytes().HexString(),
		DisplayName: info.BestName(),
		Trackers:    dedupe(trackers),
		TotalLength: info.TotalLength(),
		FileCount:   len(info.UpvertedFiles()),
		Raw:         data,
	}, nil
}
