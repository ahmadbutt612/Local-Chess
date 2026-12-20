// "localchess/native" method channel for the Windows app: things that need the
// platform thread (COM file dialogs) or elevation (running the updater).
//
//  saveFile   {fileName, text, filterName, ext} -> saved path, or null
//  openFile   {filterName, ext}                 -> file contents, or null
//  shellOpen  {file, args}                      -> true if started
#include "native_channel.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <windows.h>

#include <fstream>
#include <memory>
#include <optional>
#include <string>

namespace {

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
HWND g_window = nullptr;

std::wstring Widen(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                              nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(),
                      n);
  return w;
}

std::string Narrow(const std::wstring& w) {
  if (w.empty()) return std::string();
  int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                              nullptr, 0, nullptr, nullptr);
  std::string s(n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(),
                      n, nullptr, nullptr);
  return s;
}

std::string GetString(const flutter::EncodableMap& map, const char* key,
                      const std::string& fallback = "") {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
  return fallback;
}

// Shows a COM file dialog; returns the chosen path.
std::optional<std::wstring> RunFileDialog(bool save, const std::wstring& name,
                                          const std::wstring& filterName,
                                          const std::wstring& ext) {
  IFileDialog* dialog = nullptr;
  HRESULT hr = CoCreateInstance(
      save ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, save ? IID_IFileSaveDialog : IID_IFileOpenDialog,
      reinterpret_cast<void**>(&dialog));
  if (FAILED(hr) || dialog == nullptr) return std::nullopt;

  const std::wstring pattern = L"*." + ext;
  COMDLG_FILTERSPEC filters[] = {
      {filterName.c_str(), pattern.c_str()},
      {L"All files", L"*.*"},
  };
  dialog->SetFileTypes(2, filters);
  dialog->SetFileTypeIndex(1);
  dialog->SetDefaultExtension(ext.c_str());
  if (save && !name.empty()) dialog->SetFileName(name.c_str());

  std::optional<std::wstring> path;
  if (SUCCEEDED(dialog->Show(g_window))) {
    IShellItem* item = nullptr;
    if (SUCCEEDED(dialog->GetResult(&item)) && item != nullptr) {
      PWSTR raw = nullptr;
      if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &raw)) && raw) {
        path = std::wstring(raw);
        CoTaskMemFree(raw);
      }
      item->Release();
    }
  }
  dialog->Release();
  return path;
}

void HandleCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  const flutter::EncodableMap empty;
  const flutter::EncodableMap& map = args ? *args : empty;

  if (call.method_name() == "saveFile") {
    auto path = RunFileDialog(true, Widen(GetString(map, "fileName", "game.pgn")),
                              Widen(GetString(map, "filterName", "PGN files")),
                              Widen(GetString(map, "ext", "pgn")));
    if (!path) {
      result->Success();
      return;
    }
    std::ofstream out(*path, std::ios::binary | std::ios::trunc);
    const std::string text = GetString(map, "text");
    out.write(text.data(), static_cast<std::streamsize>(text.size()));
    if (!out.good()) {
      result->Error("save", "Could not write the file.");
      return;
    }
    result->Success(flutter::EncodableValue(Narrow(*path)));
  } else if (call.method_name() == "openFile") {
    auto path = RunFileDialog(false, L"",
                              Widen(GetString(map, "filterName", "PGN files")),
                              Widen(GetString(map, "ext", "pgn")));
    if (!path) {
      result->Success();
      return;
    }
    std::ifstream in(*path, std::ios::binary);
    if (!in) {
      result->Error("open", "Could not read the file.");
      return;
    }
    in.seekg(0, std::ios::end);
    const auto size = static_cast<long long>(in.tellg());
    if (size > 10LL * 1024 * 1024) {
      result->Error("open", "The file is too large.");
      return;
    }
    in.seekg(0, std::ios::beg);
    std::string text(static_cast<size_t>(size), '\0');
    in.read(text.data(), size);
    if (text.size() >= 3 && static_cast<unsigned char>(text[0]) == 0xEF &&
        static_cast<unsigned char>(text[1]) == 0xBB &&
        static_cast<unsigned char>(text[2]) == 0xBF) {
      text.erase(0, 3);  // UTF-8 byte order mark
    }
    result->Success(flutter::EncodableValue(text));
  } else if (call.method_name() == "shellOpen") {
    const std::wstring file = Widen(GetString(map, "file"));
    const std::wstring params = Widen(GetString(map, "args"));
    // ShellExecute (unlike CreateProcess) shows the UAC prompt when the
    // program asks for administrator rights, e.g. the setup program.
    auto r = reinterpret_cast<INT_PTR>(
        ShellExecuteW(g_window, L"open", file.c_str(),
                      params.empty() ? nullptr : params.c_str(), nullptr,
                      SW_SHOWNORMAL));
    result->Success(flutter::EncodableValue(r > 32));
  } else {
    result->NotImplemented();
  }
}

}  // namespace

void RegisterNativeChannel(flutter::BinaryMessenger* messenger, HWND window) {
  g_window = window;
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "localchess/native",
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(HandleCall);
}

void UnregisterNativeChannel() { g_channel = nullptr; }
