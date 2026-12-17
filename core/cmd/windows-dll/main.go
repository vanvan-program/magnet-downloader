//go:build windows

// Command windows-dll builds the shared core as a Windows DLL (c-shared) that
// the Flutter desktop client loads through dart:ffi.
//
//	go build -buildmode=c-shared -o ../../build/windows/mdcore.dll ./cmd/windows-dll
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"unsafe"

	"github.com/vanvan-program/magnet-downloader/core/pkg/api"
)

//export MDVersion
func MDVersion() *C.char { return C.CString(api.CoreVersion()) }

//export MDInit
func MDInit(dataDir *C.char) *C.char { return C.CString(api.Init(C.GoString(dataDir))) }

//export MDShutdown
func MDShutdown() *C.char { return C.CString(api.Shutdown()) }

//export MDParseMagnet
func MDParseMagnet(raw *C.char) *C.char { return C.CString(api.ParseMagnet(C.GoString(raw))) }

//export MDExtractMagnet
func MDExtractMagnet(text *C.char) *C.char { return C.CString(api.ExtractMagnet(C.GoString(text))) }

//export MDAddMagnet
func MDAddMagnet(raw *C.char, savePath *C.char) *C.char {
	return C.CString(api.AddMagnet(C.GoString(raw), C.GoString(savePath)))
}

//export MDAddTorrentFile
func MDAddTorrentFile(base64Data *C.char, savePath *C.char) *C.char {
	return C.CString(api.AddTorrentFile(C.GoString(base64Data), C.GoString(savePath)))
}

//export MDAddTorrentPath
func MDAddTorrentPath(filePath *C.char, savePath *C.char) *C.char {
	return C.CString(api.AddTorrentPath(C.GoString(filePath), C.GoString(savePath)))
}

//export MDRetryTask
func MDRetryTask(id C.longlong) *C.char { return C.CString(api.RetryTask(int64(id))) }

//export MDConfirmTask
func MDConfirmTask(id C.longlong, selectedJSON *C.char) *C.char {
	return C.CString(api.ConfirmTask(int64(id), C.GoString(selectedJSON)))
}

//export MDUpdateSelection
func MDUpdateSelection(id C.longlong, selectedJSON *C.char) *C.char {
	return C.CString(api.UpdateSelection(int64(id), C.GoString(selectedJSON)))
}

//export MDPauseTask
func MDPauseTask(id C.longlong) *C.char { return C.CString(api.PauseTask(int64(id))) }

//export MDResumeTask
func MDResumeTask(id C.longlong) *C.char { return C.CString(api.ResumeTask(int64(id))) }

//export MDRemoveTask
func MDRemoveTask(id C.longlong, deleteFiles C.int) *C.char {
	return C.CString(api.RemoveTask(int64(id), deleteFiles != 0))
}

//export MDListTasks
func MDListTasks() *C.char { return C.CString(api.ListTasks()) }

//export MDPollEvents
func MDPollEvents() *C.char { return C.CString(api.PollEvents()) }

//export MDGetConfig
func MDGetConfig() *C.char { return C.CString(api.GetConfig()) }

//export MDUpdateConfig
func MDUpdateConfig(patchJSON *C.char) *C.char {
	return C.CString(api.UpdateConfig(C.GoString(patchJSON)))
}

//export MDDefaultDownloadDir
func MDDefaultDownloadDir() *C.char { return C.CString(api.DefaultDownloadDir()) }

//export MDFree
func MDFree(p *C.char) {
	if p != nil {
		C.free(unsafe.Pointer(p))
	}
}

func main() {}
