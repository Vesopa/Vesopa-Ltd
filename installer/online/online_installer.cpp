// Vesopa online installer (2026-12-11).
//
// The owner: "an installer online checking current pc and not installed
// modules and install if needed. Like a Microsoft Store installer, not the
// offline installer ... Vesopa brand logo without the icon and Vesopa branded
// colours rectangle with borders ... Checking, connecting, downloading,
// installing."
//
// One small program per app (VesopaEPOS-Online.exe, ...), built by
// tool/build-online-installers.ps1 with the app's key, name and install id.
// It needs nothing but Windows (plain Win32, GDI+, WinHTTP, C runtime built
// in), and does, in order:
//
//   1. Checking     Windows 10 1607 or later, 64-bit, free space, the version
//                   already installed (the Inno Setup id, as the offline
//                   installer writes it), the Visual C++ runtime and, for the
//                   till, its firewall rules and the network helper service.
//   2. Connecting   https://admin.vesopa.com/install/<app>.json: the newest
//                   published version, its signed download address and SHA-256.
//   3. Downloading  the offline installer (and Microsoft's VC++ runtime when it
//                   is missing), with progress; the SHA-256 must match.
//   4. Installing   the offline installer, silently, for this user (keeps the
//                   app's data, closes a running copy first); then, behind ONE
//                   Windows administrator prompt and only if something is
//                   missing: the VC++ runtime, the till's firewall rules and
//                   its network helper. Declined, the app still works: the till
//                   offers those again in its Settings.
//
// Look: dark rectangle (#0B0E0A) with a lime border (#A5C715), the Vesopa
// wordmark (no app icon), Archivo, cream text (#F2EFE6), lime progress.

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <bcrypt.h>
#include <objidl.h>
#include <gdiplus.h>
#include <shellapi.h>
#include <shlobj.h>
#include <winhttp.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "resource.h"

#pragma comment(lib, "gdiplus.lib")
#pragma comment(lib, "winhttp.lib")
#pragma comment(lib, "bcrypt.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "ole32.lib")

#ifndef APP_KEY
#error Build with tool/build-online-installers.ps1 (APP_KEY, APP_NAME, APP_GUID, APP_EXE).
#endif

#define WIDEN2(x) L##x
#define WIDEN(x) WIDEN2(x)

namespace {

const wchar_t* kAppKey = WIDEN(APP_KEY);
const wchar_t* kAppName = WIDEN(APP_NAME);
const wchar_t* kAppGuid = WIDEN(APP_GUID);
const wchar_t* kAppExe = WIDEN(APP_EXE);
const bool kIsTill = wcscmp(WIDEN(APP_KEY), L"till") == 0;

const wchar_t* kHost = L"admin.vesopa.com";
// Microsoft's latest supported v14 runtime (2015-2026). The older
// aka.ms/vs/17 one (14.44) is refused on a PC that ever had a newer one
// (found 2026-12-11: "Cannot install a product when a newer version is
// installed").
const wchar_t* kVcUrl = L"https://aka.ms/vc14/vc_redist.x64.exe";

// Brand (vesopasoftware.com palette).
const Gdiplus::Color kInk(255, 0x0B, 0x0E, 0x0A);
const Gdiplus::Color kLime(255, 0xA5, 0xC7, 0x15);
const Gdiplus::Color kLimeDeep(255, 0x5E, 0x7A, 0x0E);
const Gdiplus::Color kCream(255, 0xF2, 0xEF, 0xE6);
const Gdiplus::Color kMuted(255, 0x9A, 0x9C, 0x92);
const Gdiplus::Color kTrack(255, 0x23, 0x28, 0x20);
const Gdiplus::Color kWarn(255, 0xF2, 0x8B, 0x5B);

enum Step { kChecking = 0, kConnecting, kDownloading, kInstalling, kDone };
enum Outcome { kWorking, kSucceeded, kUpToDate, kFailed };

// What the window shows; written by the worker, read by the timer.
struct State {
  CRITICAL_SECTION lock;
  Step step = kChecking;
  Outcome outcome = kWorking;
  std::wstring headline;   // big line under the app name
  std::wstring detail;     // small line above the bar
  std::wstring note;       // extra line on the result (skipped extras, ...)
  std::wstring summary;    // each step's time, and the server's checks
  double progress = -1;    // 0..1, or <0 for "busy" (moving bar)
  std::wstring installDir; // after install, for Open
};
State g;
std::atomic<bool> g_cancel{false};
// Windows has to restart before the VC++ runtime can go on (owner,
// 2026-12-11: "if restart showing then add restart and later button").
std::atomic<bool> g_restart{false};
HWND g_hwnd = nullptr;
HANDLE g_worker = nullptr;
std::wstring g_log;

void Set(Step step, const std::wstring& headline, const std::wstring& detail, double progress) {
  EnterCriticalSection(&g.lock);
  g.step = step;
  g.headline = headline;
  g.detail = detail;
  g.progress = progress;
  LeaveCriticalSection(&g.lock);
}

void SetProgress(double p, const std::wstring& detail) {
  EnterCriticalSection(&g.lock);
  g.progress = p;
  g.detail = detail;
  LeaveCriticalSection(&g.lock);
}

void Log(const std::wstring& line) {
  if (g_log.empty()) return;
  FILE* f = nullptr;
  if (_wfopen_s(&f, g_log.c_str(), L"a, ccs=UTF-8") == 0 && f) {
    SYSTEMTIME t;
    GetLocalTime(&t);
    fwprintf(f, L"%04d-%02d-%02d %02d:%02d:%02d %s\n", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute,
             t.wSecond, line.c_str());
    fclose(f);
  }
}

std::wstring TempDir() {
  wchar_t buf[MAX_PATH];
  GetTempPathW(MAX_PATH, buf);
  std::wstring d = std::wstring(buf) + L"VesopaOnline\\";
  CreateDirectoryW(d.c_str(), nullptr);
  return d;
}

std::wstring PathName(const std::wstring& path) {
  size_t i = path.find_last_of(L"\\/");
  return i == std::wstring::npos ? path : path.substr(i + 1);
}

std::wstring Mb(double bytes) {
  wchar_t b[32];
  swprintf_s(b, L"%.1f MB", bytes / (1024.0 * 1024.0));
  return b;
}

// ---- Checking ----------------------------------------------------------------

struct Pc {
  DWORD major = 0, minor = 0, build = 0;
  bool x64 = false;
  ULONGLONG freeBytes = 0;
  std::wstring installed;   // DisplayVersion, or empty
  std::wstring installDir;
  bool vcRuntime = false;
  bool lanRule = true, printRule = true, helper = true;  // till only
};

void WindowsVersion(Pc& pc) {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);
  auto fn = reinterpret_cast<RtlGetVersionFn>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
  OSVERSIONINFOW v{sizeof(v)};
  if (fn && fn(&v) == 0) {
    pc.major = v.dwMajorVersion;
    pc.minor = v.dwMinorVersion;
    pc.build = v.dwBuildNumber;
  }
  SYSTEM_INFO si;
  GetNativeSystemInfo(&si);
  pc.x64 = si.wProcessorArchitecture == PROCESSOR_ARCHITECTURE_AMD64 ||
           si.wProcessorArchitecture == 12 /* ARM64: runs x64 apps */;
}

bool ReadString(HKEY root, const std::wstring& key, const wchar_t* name, REGSAM view, std::wstring& out) {
  HKEY h;
  if (RegOpenKeyExW(root, key.c_str(), 0, KEY_READ | view, &h) != ERROR_SUCCESS) return false;
  wchar_t buf[1024];
  DWORD size = sizeof(buf), type = 0;
  bool ok = RegQueryValueExW(h, name, nullptr, &type, reinterpret_cast<BYTE*>(buf), &size) == ERROR_SUCCESS &&
            (type == REG_SZ || type == REG_EXPAND_SZ);
  RegCloseKey(h);
  if (ok) out.assign(buf, wcsnlen(buf, size / sizeof(wchar_t)));
  return ok;
}

void Installed(Pc& pc) {
  // Inno Setup's key: {GUID}_is1, per user (PrivilegesRequired=lowest) or, if
  // someone installed it for everyone, per machine.
  std::wstring key = std::wstring(L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{") + kAppGuid + L"}_is1";
  for (HKEY root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    for (REGSAM view : {KEY_WOW64_64KEY, KEY_WOW64_32KEY}) {
      std::wstring v;
      if (ReadString(root, key, L"DisplayVersion", view, v)) {
        pc.installed = v;
        ReadString(root, key, L"InstallLocation", view, pc.installDir);
        return;
      }
    }
  }
}

bool VcRuntime() {
  HKEY h;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64", 0,
                    KEY_READ | KEY_WOW64_64KEY, &h) != ERROR_SUCCESS)
    return false;
  DWORD v = 0, size = sizeof(v);
  bool ok = RegQueryValueExW(h, L"Installed", nullptr, nullptr, reinterpret_cast<BYTE*>(&v), &size) == ERROR_SUCCESS && v == 1;
  RegCloseKey(h);
  return ok;
}

// The runtime installer Windows keeps for the x64 runtime it lists, if any
// (Package Cache). Used to repair it when its entry says "installed" but the
// runtime itself is gone.
std::wstring RegisteredVcBundle() {
  const wchar_t* root = L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall";
  for (REGSAM view : {KEY_WOW64_32KEY, KEY_WOW64_64KEY}) {
    HKEY h;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, root, 0, KEY_READ | view, &h) != ERROR_SUCCESS) continue;
    wchar_t name[256];
    for (DWORD i = 0;; ++i) {
      DWORD len = 256;
      if (RegEnumKeyExW(h, i, name, &len, nullptr, nullptr, nullptr, nullptr) != ERROR_SUCCESS) break;
      std::wstring key = std::wstring(root) + L"\\" + name, display, cache;
      if (!ReadString(HKEY_LOCAL_MACHINE, key, L"DisplayName", view, display)) continue;
      if (display.find(L"Visual C++") == std::wstring::npos || display.find(L"Redistributable (x64)") == std::wstring::npos) continue;
      if (ReadString(HKEY_LOCAL_MACHINE, key, L"BundleCachePath", view, cache) &&
          GetFileAttributesW(cache.c_str()) != INVALID_FILE_ATTRIBUTES) {
        RegCloseKey(h);
        return cache;
      }
    }
    RegCloseKey(h);
  }
  return L"";
}

// Runs a program hidden and gives its exit code (or -1).
int RunHidden(const std::wstring& exe, const std::wstring& args, DWORD timeoutMs = 120000) {
  std::wstring cmd = L"\"" + exe + L"\" " + args;
  STARTUPINFOW si{sizeof(si)};
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi{};
  std::vector<wchar_t> buf(cmd.begin(), cmd.end());
  buf.push_back(0);
  if (!CreateProcessW(nullptr, buf.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi))
    return -1;
  DWORD code = static_cast<DWORD>(-1);
  if (WaitForSingleObject(pi.hProcess, timeoutMs) == WAIT_OBJECT_0) GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return static_cast<int>(code);
}

std::wstring SystemExe(const wchar_t* name) {
  wchar_t dir[MAX_PATH];
  GetSystemDirectoryW(dir, MAX_PATH);
  return std::wstring(dir) + L"\\" + name;
}

bool FirewallRule(const wchar_t* name) {
  return RunHidden(SystemExe(L"netsh.exe"), std::wstring(L"advfirewall firewall show rule name=\"") + name + L"\"", 30000) == 0;
}

bool HelperService() {
  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!scm) return true;  // cannot tell: do not ask for it
  SC_HANDLE s = OpenServiceW(scm, L"VesopaNetHelper", SERVICE_QUERY_STATUS);
  bool ok = s != nullptr;
  if (s) CloseServiceHandle(s);
  CloseServiceHandle(scm);
  return ok;
}

// Compares "1.16.67" style versions: <0, 0, >0.
int CompareVersions(const std::wstring& a, const std::wstring& b) {
  size_t i = 0, j = 0;
  while (i < a.size() || j < b.size()) {
    long x = 0, y = 0;
    while (i < a.size() && a[i] != L'.' && a[i] != L'+') x = x * 10 + (iswdigit(a[i]) ? a[i] - L'0' : 0), ++i;
    while (j < b.size() && b[j] != L'.' && b[j] != L'+') y = y * 10 + (iswdigit(b[j]) ? b[j] - L'0' : 0), ++j;
    if (x != y) return x < y ? -1 : 1;
    if (i < a.size() && a[i] == L'+') i = a.size();
    if (j < b.size() && b[j] == L'+') j = b.size();
    if (i < a.size()) ++i;
    if (j < b.size()) ++j;
  }
  return 0;
}

// ---- Connecting and downloading (WinHTTP) ----------------------------------------

struct Url {
  std::wstring host, path;
  INTERNET_PORT port = INTERNET_DEFAULT_HTTPS_PORT;
  bool https = true;
};

bool ParseUrl(const std::wstring& s, Url& u) {
  URL_COMPONENTS c{sizeof(c)};
  wchar_t host[256], path[2048], extra[2048];
  c.lpszHostName = host;
  c.dwHostNameLength = 256;
  c.lpszUrlPath = path;
  c.dwUrlPathLength = 2048;
  c.lpszExtraInfo = extra;
  c.dwExtraInfoLength = 2048;
  if (!WinHttpCrackUrl(s.c_str(), 0, 0, &c)) return false;
  u.host.assign(host, c.dwHostNameLength);
  u.path.assign(path, c.dwUrlPathLength);
  u.path.append(extra, c.dwExtraInfoLength);
  u.port = c.nPort;
  u.https = c.nScheme == INTERNET_SCHEME_HTTPS;
  return true;
}

// GET into memory (small) or a file (big), with progress. Follows redirects.
// Returns an empty string on success, else a sentence for the screen.
std::wstring HttpGet(const std::wstring& url, std::string* body, const std::wstring& file,
                     void (*onProgress)(ULONGLONG got, ULONGLONG total, double perSec)) {
  Url u;
  if (!ParseUrl(url, u)) return L"The download address is not valid.";
  HINTERNET s = WinHttpOpen(L"VesopaOnlineInstaller/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                            WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  if (!s) return L"Windows could not open an internet connection.";
  // Windows 10 1607: TLS 1.2 is not on by default for WinHTTP everywhere.
  DWORD protocols = 0x00000800 /* TLS1_2 */ | 0x00002000 /* TLS1_3 */;
  WinHttpSetOption(s, WINHTTP_OPTION_SECURE_PROTOCOLS, &protocols, sizeof(protocols));
  WinHttpSetTimeouts(s, 15000, 15000, 30000, 60000);
  std::wstring err;
  HINTERNET c = WinHttpConnect(s, u.host.c_str(), u.port, 0);
  HINTERNET r = c ? WinHttpOpenRequest(c, L"GET", u.path.c_str(), nullptr, WINHTTP_NO_REFERER,
                                       WINHTTP_DEFAULT_ACCEPT_TYPES, u.https ? WINHTTP_FLAG_SECURE : 0)
                  : nullptr;
  HANDLE out = INVALID_HANDLE_VALUE;
  if (!r || !WinHttpSendRequest(r, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) ||
      !WinHttpReceiveResponse(r, nullptr)) {
    DWORD e = GetLastError();
    Log(L"http error " + std::to_wstring(e) + L" for " + u.host);
    err = (e == ERROR_WINHTTP_NAME_NOT_RESOLVED || e == ERROR_WINHTTP_CANNOT_CONNECT || e == ERROR_WINHTTP_TIMEOUT)
              ? L"No internet connection. Check this PC is online, then press Try again."
              : L"Could not reach Vesopa (" + std::to_wstring(e) + L"). Press Try again.";
    goto done;
  }
  {
    DWORD status = 0, size = sizeof(status);
    WinHttpQueryHeaders(r, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, nullptr, &status, &size, nullptr);
    if (status != 200) {
      Log(L"http status " + std::to_wstring(status) + L" for " + url);
      err = status == 404 ? L"Vesopa has no published version of this app yet."
                          : L"Vesopa's server answered " + std::to_wstring(status) + L". Try again later.";
      goto done;
    }
    ULONGLONG total = 0;
    wchar_t len[32];
    DWORD lenSize = sizeof(len);
    if (WinHttpQueryHeaders(r, WINHTTP_QUERY_CONTENT_LENGTH, nullptr, len, &lenSize, nullptr)) total = _wcstoui64(len, nullptr, 10);
    if (!file.empty()) {
      out = CreateFileW(file.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (out == INVALID_HANDLE_VALUE) {
        err = L"Could not save the download on this PC.";
        goto done;
      }
    }
    ULONGLONG got = 0;
    ULONGLONG started = GetTickCount64(), lastTick = 0;
    std::vector<char> buf(256 * 1024);
    for (;;) {
      if (g_cancel) {
        err = L"Cancelled.";
        goto done;
      }
      DWORD read = 0;
      if (!WinHttpReadData(r, buf.data(), static_cast<DWORD>(buf.size()), &read)) {
        err = L"The download stopped. Check the internet, then press Try again.";
        goto done;
      }
      if (read == 0) break;
      if (body) body->append(buf.data(), read);
      if (out != INVALID_HANDLE_VALUE) {
        DWORD w = 0;
        if (!WriteFile(out, buf.data(), read, &w, nullptr) || w != read) {
          err = L"Could not save the download: is the disk full?";
          goto done;
        }
      }
      got += read;
      ULONGLONG now = GetTickCount64();
      if (onProgress && now - lastTick > 120) {
        lastTick = now;
        double secs = std::max(0.001, (now - started) / 1000.0);
        onProgress(got, total, got / secs);
      }
    }
    if (onProgress) onProgress(got, total ? total : got, 0);
  }
done:
  if (out != INVALID_HANDLE_VALUE) {
    CloseHandle(out);
    if (!err.empty()) DeleteFileW(file.c_str());
  }
  if (r) WinHttpCloseHandle(r);
  if (c) WinHttpCloseHandle(c);
  WinHttpCloseHandle(s);
  return err;
}

// The few fields of the install answer. Values have no escapes we need.
std::string JsonValue(const std::string& j, const char* key) {
  std::string k = std::string("\"") + key + "\"";
  size_t p = j.find(k);
  if (p == std::string::npos) return "";
  p = j.find(':', p + k.size());
  if (p == std::string::npos) return "";
  ++p;
  while (p < j.size() && (j[p] == ' ' || j[p] == '\t')) ++p;
  if (p < j.size() && j[p] == '"') {
    size_t e = j.find('"', p + 1);
    std::string v = j.substr(p + 1, e == std::string::npos ? std::string::npos : e - p - 1);
    std::string clean;
    for (size_t i = 0; i < v.size(); ++i) {
      if (v[i] == '\\' && i + 1 < v.size() && v[i + 1] == '/') continue;
      clean.push_back(v[i]);
    }
    return clean;
  }
  size_t e = j.find_first_of(",}", p);
  return j.substr(p, e == std::string::npos ? std::string::npos : e - p);
}

std::wstring Wide(const std::string& s) {
  if (s.empty()) return L"";
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, 0);
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::wstring Sha256(const std::wstring& file) {
  HANDLE f = CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
  if (f == INVALID_HANDLE_VALUE) return L"";
  BCRYPT_ALG_HANDLE alg = nullptr;
  BCRYPT_HASH_HANDLE h = nullptr;
  std::wstring hex;
  if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) == 0 &&
      BCryptCreateHash(alg, &h, nullptr, 0, nullptr, 0, 0) == 0) {
    std::vector<BYTE> buf(1 << 20);
    DWORD read = 0;
    while (ReadFile(f, buf.data(), static_cast<DWORD>(buf.size()), &read, nullptr) && read) BCryptHashData(h, buf.data(), read, 0);
    BYTE digest[32];
    if (BCryptFinishHash(h, digest, 32, 0) == 0) {
      wchar_t b[3];
      for (BYTE d : digest) swprintf_s(b, L"%02x", d), hex += b;
    }
  }
  if (h) BCryptDestroyHash(h);
  if (alg) BCryptCloseAlgorithmProvider(alg, 0);
  CloseHandle(f);
  return hex;
}

// POST a small JSON body; the answer in `answer`. Empty string = sent.
std::wstring HttpPostJson(const std::wstring& url, const std::string& json, std::string& answer) {
  Url u;
  if (!ParseUrl(url, u)) return L"bad address";
  HINTERNET s = WinHttpOpen(L"VesopaOnlineInstaller/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME,
                            WINHTTP_NO_PROXY_BYPASS, 0);
  if (!s) return L"no session";
  DWORD protocols = 0x00000800 | 0x00002000;
  WinHttpSetOption(s, WINHTTP_OPTION_SECURE_PROTOCOLS, &protocols, sizeof(protocols));
  WinHttpSetTimeouts(s, 8000, 8000, 10000, 10000);
  std::wstring err;
  HINTERNET c = WinHttpConnect(s, u.host.c_str(), u.port, 0);
  HINTERNET r = c ? WinHttpOpenRequest(c, L"POST", u.path.c_str(), nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                                       u.https ? WINHTTP_FLAG_SECURE : 0)
                  : nullptr;
  const wchar_t* headers = L"Content-Type: application/json\r\n";
  if (!r || !WinHttpSendRequest(r, headers, static_cast<DWORD>(-1L), const_cast<char*>(json.data()),
                                static_cast<DWORD>(json.size()), static_cast<DWORD>(json.size()), 0) ||
      !WinHttpReceiveResponse(r, nullptr)) {
    err = L"unreachable " + std::to_wstring(GetLastError());
  } else {
    char buf[4096];
    DWORD read = 0;
    while (WinHttpReadData(r, buf, sizeof(buf), &read) && read) answer.append(buf, read);
  }
  if (r) WinHttpCloseHandle(r);
  if (c) WinHttpCloseHandle(c);
  WinHttpCloseHandle(s);
  return err;
}

std::string JsonEscape(const std::wstring& w) {
  int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string u(n, 0);
  WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), u.data(), n, nullptr, nullptr);
  std::string out;
  for (char ch : u) {
    if (ch == '"' || ch == '\\') out += '\\', out += ch;
    else if (static_cast<unsigned char>(ch) < 0x20) out += ' ';
    else out += ch;
  }
  return out;
}

// The install session the server gave (GET /install/<app>.json).
std::string g_session;

// What the server said about one step.
struct Verdict {
  bool reached = false;   // the server answered
  int verified = -1;      // -1 not checked, 0 no, 1 yes
  std::wstring message;
  long serverMs = -1;
  ULONGLONG roundTripMs = 0;
};

// Tells the server about one step, timed on this PC in milliseconds; the
// server records it, times it and checks what it can (owner, 2026-12-11:
// "the server interacts and verifies every step in milliseconds").
// `data` is the inside of a JSON object, e.g. "\"sha256\":\"...\"".
Verdict Report(const char* step, const char* status, ULONGLONG ms, const std::wstring& detail, const std::string& data = "") {
  Verdict v;
  if (g_session.empty()) return v;
  std::string json = std::string("{\"session\":\"") + g_session + "\",\"step\":\"" + step + "\",\"status\":\"" + status +
                     "\",\"ms\":" + std::to_string(ms) + ",\"detail\":\"" + JsonEscape(detail) + "\",\"data\":{" + data + "}}";
  std::string answer;
  ULONGLONG t0 = GetTickCount64();
  std::wstring err = HttpPostJson(std::wstring(L"https://") + kHost + L"/install/" + kAppKey + L"/events", json, answer);
  v.roundTripMs = GetTickCount64() - t0;
  if (!err.empty()) {
    Log(std::wstring(L"report ") + Wide(step) + L" not delivered: " + err);
    return v;
  }
  v.reached = JsonValue(answer, "ok") == "true";
  std::string ver = JsonValue(answer, "verified");
  v.verified = ver == "true" ? 1 : ver == "false" ? 0 : -1;
  v.message = Wide(JsonValue(answer, "message"));
  std::string sm = JsonValue(answer, "server_ms");
  if (!sm.empty()) v.serverMs = atol(sm.c_str());
  Log(std::wstring(L"report ") + Wide(step) + L" " + Wide(status) + L" " + std::to_wstring(ms) + L" ms -> server " +
      std::to_wstring(v.serverMs) + L" ms, round trip " + std::to_wstring(v.roundTripMs) + L" ms" +
      (v.verified == 1 ? L", verified" : v.verified == 0 ? L", NOT verified" : L""));
  return v;
}

std::wstring Ms(ULONGLONG ms) {
  wchar_t b[32];
  if (ms < 1000) swprintf_s(b, L"%llu ms", ms);
  else swprintf_s(b, L"%.1f s", ms / 1000.0);
  return b;
}

void DownloadProgress(ULONGLONG got, ULONGLONG total, double perSec) {
  std::wstring d = Mb(static_cast<double>(got));
  if (total) d += L" of " + Mb(static_cast<double>(total));
  if (perSec > 0) d += L"  ·  " + Mb(perSec) + L"/s";
  SetProgress(total ? static_cast<double>(got) / total : -1, d);
}

// ---- Administrator extras ------------------------------------------------------

// Run as administrator by the installer itself:
//   --admin-extras <flags> "<install dir>" "<vc_redist path>"
// flags: v = VC++ runtime, l = local link rule, p = printing rule, h = helper.
int AdminExtras(int argc, wchar_t** argv) {
  if (argc < 5) return 2;
  std::wstring flags = argv[2], dir = argv[3], vc = argv[4];
  int failed = 0;
  std::wstring netsh = SystemExe(L"netsh.exe");
  bool restart = false;
  if (flags.find(L'v') != std::wstring::npos && !vc.empty()) {
    // Checked, never assumed (2026-12-11): Microsoft's installer can answer
    // "done" and change nothing.
    int c = RunHidden(vc, L"/install /quiet /norestart", 600000);
    restart |= c == 3010 || c == 1641;
    if (!VcRuntime()) {
      // A newer runtime is still listed but gone: repair that one, from
      // the copy Windows keeps, else the downloaded one.
      std::wstring cached = RegisteredVcBundle();
      c = RunHidden(cached.empty() ? vc : cached, L"/repair /quiet /norestart", 600000);
      restart |= c == 3010 || c == 1641;
    }
    if (!VcRuntime()) {
      // Windows Installer will not work until Windows restarts (0x8007015E).
      if (restart) return 10;
      failed++;
    }
  }
  if (flags.find(L'l') != std::wstring::npos) {
    RunHidden(netsh, L"advfirewall firewall delete rule name=\"Vesopa local link\"");
    failed += RunHidden(netsh, L"advfirewall firewall add rule name=\"Vesopa local link\" dir=in action=allow protocol=TCP localport=47821 profile=any") != 0;
    failed += RunHidden(netsh, L"advfirewall firewall add rule name=\"Vesopa local link\" dir=in action=allow protocol=UDP localport=47820 profile=any") != 0;
  }
  if (flags.find(L'p') != std::wstring::npos) {
    RunHidden(netsh, L"advfirewall firewall delete rule name=\"Vesopa printing\"");
    failed += RunHidden(netsh, L"advfirewall firewall add rule name=\"Vesopa printing\" dir=in action=allow protocol=TCP localport=8631 profile=private,domain") != 0;
    failed += RunHidden(netsh, L"advfirewall firewall add rule name=\"Vesopa printing\" dir=in action=allow protocol=UDP localport=5353 profile=private,domain") != 0;
  }
  if (flags.find(L'h') != std::wstring::npos) {
    std::wstring helper = dir + L"\\vesopa_nethelper.exe";
    if (GetFileAttributesW(helper.c_str()) != INVALID_FILE_ATTRIBUTES) failed += RunHidden(helper, L"install", 120000) != 0;
  }
  return failed;
}

// Asks Windows for the administrator once. 0 done, 1 some failed, -1 declined.
int RunAdminExtras(const std::wstring& flags, const std::wstring& dir, const std::wstring& vc) {
  wchar_t self[MAX_PATH];
  GetModuleFileNameW(nullptr, self, MAX_PATH);
  std::wstring params = L"--admin-extras " + flags + L" \"" + dir + L"\" \"" + vc + L"\"";
  SHELLEXECUTEINFOW ei{sizeof(ei)};
  ei.fMask = SEE_MASK_NOCLOSEPROCESS;
  ei.hwnd = g_hwnd;
  ei.lpVerb = L"runas";
  ei.lpFile = self;
  ei.lpParameters = params.c_str();
  ei.nShow = SW_HIDE;
  if (!ShellExecuteExW(&ei) || !ei.hProcess) return -1;
  WaitForSingleObject(ei.hProcess, INFINITE);
  DWORD code = 1;
  GetExitCodeProcess(ei.hProcess, &code);
  CloseHandle(ei.hProcess);
  return code == 0 ? 0 : code == 10 ? 10 : 1;  // 10: Windows restart needed
}

// ---- The work ---------------------------------------------------------------------

ULONGLONG g_started = 0;
const char* g_stepName = "checking";

void AddSummary(const std::wstring& part) {
  EnterCriticalSection(&g.lock);
  if (!g.summary.empty()) g.summary += L"  \u00B7  ";
  g.summary += part;
  LeaveCriticalSection(&g.lock);
}

void Fail(const std::wstring& why) {
  Log(L"failed: " + why);
  Report(g_cancel ? "cancelled" : "failed", "fail", GetTickCount64() - g_started, why,
         std::string("\"at\":\"") + g_stepName + "\"");
  EnterCriticalSection(&g.lock);
  g.outcome = kFailed;
  g.headline = L"Something stopped the install";
  g.detail = why;
  g.progress = 0;
  LeaveCriticalSection(&g.lock);
}

DWORD WINAPI Work(void*) {
  g_cancel = false;
  EnterCriticalSection(&g.lock);
  g.outcome = kWorking;
  g.note.clear();
  g.summary.clear();
  LeaveCriticalSection(&g.lock);
  g_restart = false;
  g_session.clear();
  g_started = GetTickCount64();
  ULONGLONG t = g_started;
  g_stepName = "checking";

  // 1. Checking
  Set(kChecking, L"Checking this PC", L"Windows, space and what is already installed", -1);
  Pc pc;
  WindowsVersion(pc);
  Log(L"windows " + std::to_wstring(pc.major) + L"." + std::to_wstring(pc.minor) + L"." + std::to_wstring(pc.build) +
      (pc.x64 ? L" 64-bit" : L" 32-bit"));
  if (pc.major < 10 || (pc.major == 10 && pc.build < 14393)) {
    Fail(std::wstring(kAppName) + L" needs Windows 10 (version 1607) or later.");
    return 0;
  }
  if (!pc.x64) {
    Fail(std::wstring(kAppName) + L" needs 64-bit Windows. This PC runs 32-bit Windows.");
    return 0;
  }
  Installed(pc);
  pc.vcRuntime = VcRuntime();
  if (kIsTill) {
    SetProgress(-1, L"Checking the till's network settings");
    pc.lanRule = FirewallRule(L"Vesopa local link");
    pc.printRule = FirewallRule(L"Vesopa printing");
    pc.helper = HelperService();
  }
  wchar_t local[MAX_PATH];
  SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, 0, local);
  ULARGE_INTEGER freeBytes{};
  GetDiskFreeSpaceExW(local, &freeBytes, nullptr, nullptr);
  pc.freeBytes = freeBytes.QuadPart;
  Log(L"installed " + (pc.installed.empty() ? std::wstring(L"none") : pc.installed) + L", vc " +
      (pc.vcRuntime ? L"yes" : L"no") + L", free " + Mb(static_cast<double>(pc.freeBytes)));
  if (g_cancel) return 0;
  ULONGLONG checkMs = GetTickCount64() - t;
  AddSummary(L"Checked " + Ms(checkMs));

  // 2. Connecting
  g_stepName = "connecting";
  t = GetTickCount64();
  Set(kConnecting, L"Connecting to Vesopa", kHost, -1);
  std::string body;
  std::wstring err = HttpGet(std::wstring(L"https://") + kHost + L"/install/" + kAppKey + L".json", &body, L"", nullptr);
  if (!err.empty()) {
    Fail(err);
    return 0;
  }
  std::wstring version = Wide(JsonValue(body, "version"));
  std::wstring url = Wide(JsonValue(body, "url"));
  std::wstring sha = Wide(JsonValue(body, "sha256"));
  std::wstring file = Wide(JsonValue(body, "file"));
  ULONGLONG size = _strtoui64(JsonValue(body, "size").c_str(), nullptr, 10);
  g_session = JsonValue(body, "session");
  Log(L"latest " + version + L" " + file);
  // What this PC found, now that there is a session to file it under.
  {
    wchar_t os[64];
    swprintf_s(os, L"%lu.%lu.%lu", pc.major, pc.minor, pc.build);
    Report("checking", "ok", checkMs, L"Windows " + std::wstring(os),
           "\"windows\":\"" + JsonEscape(os) + "\",\"installed\":\"" + JsonEscape(pc.installed) + "\",\"vc_runtime\":" +
               (pc.vcRuntime ? "true" : "false") + ",\"free_mb\":" + std::to_string(pc.freeBytes / (1024 * 1024)) +
               (kIsTill ? std::string(",\"lan_rule\":") + (pc.lanRule ? "true" : "false") + ",\"print_rule\":" +
                              (pc.printRule ? "true" : "false") + ",\"helper\":" + (pc.helper ? "true" : "false")
                        : std::string()));
  }
  ULONGLONG connectMs = GetTickCount64() - t;
  Report("connecting", "ok", connectMs, L"latest " + version);
  AddSummary(L"Connected " + Ms(connectMs));
  if (version.empty() || url.rfind(L"https://", 0) != 0 || sha.size() != 64) {
    Fail(L"Vesopa's server gave an answer this installer does not understand. Try again later.");
    return 0;
  }

  // Same or newer (a till given a newer build by hand): never moved back.
  bool same = !pc.installed.empty() && CompareVersions(pc.installed, version) >= 0;
  std::wstring extras;
  // No Visual C++ runtime step (owner, 2026-12-11: "I don't want restart"):
  // Microsoft's runtime installer can need a Windows restart, and the apps
  // carry their own runtime DLLs (helper and launcher have it built in).
  // Whether the PC has one is still reported, for information.
  if (kIsTill && !pc.lanRule) extras += L'l';
  if (kIsTill && !pc.printRule) extras += L'p';
  if (kIsTill && !pc.helper) extras += L'h';

  if (same && extras.empty()) {
    Report("done", "ok", GetTickCount64() - g_started, L"already up to date", "\"installed\":\"" + JsonEscape(pc.installed) + "\"");
    EnterCriticalSection(&g.lock);
    g.step = kDone;
    g.outcome = kUpToDate;
    g.headline = L"Already installed and up to date";
    g.detail = std::wstring(kAppName) + L" " + pc.installed + L" is on this PC.";
    g.progress = 1;
    g.installDir = pc.installDir;
    LeaveCriticalSection(&g.lock);
    return 0;
  }
  ULONGLONG need = size ? size * 4 : 600ULL * 1024 * 1024;
  if (pc.freeBytes && pc.freeBytes < need) {
    Fail(L"Not enough free space: " + Mb(static_cast<double>(need)) + L" needed, " + Mb(static_cast<double>(pc.freeBytes)) +
         L" free. Free some space, then press Try again.");
    return 0;
  }

  // 3. Downloading
  std::wstring temp = TempDir();
  std::wstring setup;
  g_stepName = "downloading";
  t = GetTickCount64();
  if (!same) {
    Set(kDownloading,
        pc.installed.empty() ? L"Downloading " + std::wstring(kAppName) + L" " + version
                             : L"Downloading the update to " + version,
        L"", 0);
    setup = temp + (file.empty() ? std::wstring(kAppKey) + L"-setup.exe" : file);
    err = HttpGet(url, nullptr, setup, DownloadProgress);
    if (!err.empty()) {
      Fail(err);
      return 0;
    }
    ULONGLONG downloadMs = GetTickCount64() - t;
    Report("downloading", "ok", downloadMs, Mb(static_cast<double>(size)));
    AddSummary(L"Downloaded " + Ms(downloadMs));

    // The fingerprint, worked out here and checked by Vesopa's server too.
    g_stepName = "verifying";
    t = GetTickCount64();
    SetProgress(-1, L"Checking the download with Vesopa");
    std::wstring got = Sha256(setup);
    if (_wcsicmp(got.c_str(), sha.c_str()) != 0) {
      DeleteFileW(setup.c_str());
      Fail(L"The download was damaged on the way (its fingerprint does not match). Press Try again.");
      return 0;
    }
    std::string gotUtf8 = JsonEscape(got);
    Verdict v = Report("verifying", "ok", GetTickCount64() - t, L"sha256", "\"sha256\":\"" + gotUtf8 + "\"");
    if (v.reached && v.verified == 0) {
      DeleteFileW(setup.c_str());
      Fail(L"Vesopa's server says this download is not the published version. Nothing was installed.");
      return 0;
    }
    AddSummary(v.verified == 1 ? L"Verified by Vesopa in " + Ms(v.roundTripMs) : L"Verified here");
  }
  std::wstring vc;
  if (extras.find(L'v') != std::wstring::npos) {
    Set(kDownloading, L"Downloading Microsoft Visual C++ runtime", L"", 0);
    vc = temp + L"vc_redist.x64.exe";
    err = HttpGet(kVcUrl, nullptr, vc, DownloadProgress);
    if (!err.empty()) {
      // The app carries its own copy of the runtime's DLLs: not a reason to stop.
      Log(L"vc runtime download failed: " + err);
      vc.clear();
      extras.erase(std::remove(extras.begin(), extras.end(), L'v'), extras.end());
    }
  }
  if (g_cancel) return 0;

  // 4. Installing
  std::wstring dir = pc.installDir;
  if (!setup.empty()) {
    Set(kInstalling, pc.installed.empty() ? L"Installing " + std::wstring(kAppName) : L"Updating " + std::wstring(kAppName),
        L"This takes a minute. " + std::wstring(kAppName) + L" closes first if it is open.", -1);
    std::wstring log = temp + std::wstring(kAppKey) + L"-setup.log";
    g_stepName = "installing";
    t = GetTickCount64();
    int code = RunHidden(setup, L"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /SP- /LOG=\"" + log + L"\"", 900000);
    Log(L"setup exit " + std::to_wstring(code));
    Report("installing", code == 0 ? "ok" : "fail", GetTickCount64() - t, L"exit " + std::to_wstring(code));
    if (code == 0) AddSummary(L"Installed " + Ms(GetTickCount64() - t));
    if (code != 0) {
      Fail(L"The install did not finish (code " + std::to_wstring(code) + L"). Close " + kAppName +
           L" if it is open, then press Try again.");
      return 0;
    }
    Pc after;
    Installed(after);
    dir = after.installDir;
  }
  if (!extras.empty()) {
    Set(kInstalling, L"Finishing the set-up", L"Windows asks for the administrator once, for the extras this PC needs.", -1);
    if (!dir.empty() && dir.back() == L'\\') dir.pop_back();
    g_stepName = "extras";
    t = GetTickCount64();
    int r = RunAdminExtras(extras, dir, vc);
    bool vcNow = VcRuntime();
    if (extras.find(L'v') != std::wstring::npos && !vcNow && r == 0) r = 1;
    if (r == 10) AddSummary(L"Restart needed for the VC++ runtime");
    Log(L"admin extras " + extras + L": " + std::to_wstring(r) + L", vc runtime now " + (vcNow ? L"yes" : L"no"));
    if (extras.find(L'v') != std::wstring::npos && vcNow) AddSummary(L"VC++ runtime installed");
    std::string ex = JsonEscape(extras);
    Report("extras", r == 0 ? "ok" : "fail", GetTickCount64() - t,
           r < 0 ? L"administrator declined" : r == 10 ? L"Windows restart needed" : L"",
           "\"extras\":\"" + ex + "\",\"result\":" + std::to_string(r) + ",\"vc_runtime\":" + (vcNow ? "true" : "false"));
    EnterCriticalSection(&g.lock);
    if (r == 10) {
      g_restart = true;
      g.note = L"Windows needs a restart to finish the Visual C++ runtime. This installer finishes it by itself after the restart; " +
               std::wstring(kAppName) + L" works meanwhile.";
    }
    else if (r < 0) g.note = kIsTill ? L"Administrator not given: the till offers the network settings again in Settings." : L"Administrator not given: the Visual C++ runtime was not installed (the app carries its own copy).";
    else if (r > 0) g.note = L"Some extras did not finish. The app works; the till offers them again in Settings.";
    LeaveCriticalSection(&g.lock);
  }
  if (!vc.empty()) DeleteFileW(vc.c_str());
  if (!setup.empty()) DeleteFileW(setup.c_str());

  // What Windows now lists, checked by the server against what it sent.
  g_stepName = "done";
  Pc now;
  Installed(now);
  Verdict fin = Report("done", "ok", GetTickCount64() - g_started, L"total",
                       "\"installed\":\"" + JsonEscape(now.installed) + "\"");
  if (fin.reached && fin.verified == 0) {
    Fail(L"The install finished, but " + fin.message + L" Press Try again.");
    return 0;
  }
  if (fin.verified == 1) AddSummary(L"Confirmed by Vesopa");
  AddSummary(L"Total " + Ms(GetTickCount64() - g_started));

  EnterCriticalSection(&g.lock);
  g.step = kDone;
  g.outcome = kSucceeded;
  g.headline = g_restart ? std::wstring(L"Restart to finish")
              : pc.installed.empty() || same ? std::wstring(kAppName) + L" is installed" : std::wstring(kAppName) + L" is up to date";
  g.detail = L"Version " + version + (pc.installed.empty() || same ? L"" : L" (was " + pc.installed + L")");
  g.progress = 1;
  g.installDir = dir;
  LeaveCriticalSection(&g.lock);
  Log(L"done");
  return 0;
}

void Start() {
  if (g_worker) {
    WaitForSingleObject(g_worker, 0);
    CloseHandle(g_worker);
  }
  g_worker = CreateThread(nullptr, 0, Work, nullptr, 0, nullptr);
}

// ---- The window -------------------------------------------------------------------

Gdiplus::PrivateFontCollection* g_fonts = nullptr;
Gdiplus::FontFamily* g_family = nullptr;
Gdiplus::Bitmap* g_wordmark = nullptr;
float g_scale = 1.0f;
int g_tick = 0;

struct Button {
  RECT r{};
  std::wstring label;
  bool primary = false;
  bool visible = false;
  int id = 0;
};
Button g_buttons[3];
int g_hot = -1;
RECT g_closeBox{};
enum { kBtnCancel = 1, kBtnOpen, kBtnClose, kBtnRetry, kBtnRestart, kBtnLater };

Gdiplus::Bitmap* PngResource(int id) {
  HRSRC r = FindResourceW(nullptr, MAKEINTRESOURCEW(id), RT_RCDATA);
  if (!r) return nullptr;
  DWORD size = SizeofResource(nullptr, r);
  void* data = LockResource(LoadResource(nullptr, r));
  HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, size);
  memcpy(GlobalLock(mem), data, size);
  GlobalUnlock(mem);
  IStream* stream = nullptr;
  if (CreateStreamOnHGlobal(mem, TRUE, &stream) != S_OK) return nullptr;
  auto* bmp = Gdiplus::Bitmap::FromStream(stream);
  stream->Release();
  return bmp;
}

void LoadFonts() {
  g_fonts = new Gdiplus::PrivateFontCollection();
  for (int id : {IDR_FONT_REGULAR, IDR_FONT_BOLD}) {
    HRSRC r = FindResourceW(nullptr, MAKEINTRESOURCEW(id), RT_RCDATA);
    if (!r) continue;
    g_fonts->AddMemoryFont(LockResource(LoadResource(nullptr, r)), SizeofResource(nullptr, r));
  }
  int found = 0;
  if (g_fonts->GetFamilyCount() > 0) {
    g_family = new Gdiplus::FontFamily();
    g_fonts->GetFamilies(1, g_family, &found);
  }
  if (!found) {
    delete g_family;
    g_family = new Gdiplus::FontFamily(L"Segoe UI");
  }
}

float S(float v) { return v * g_scale; }

void RoundRect(Gdiplus::GraphicsPath& p, Gdiplus::RectF r, float radius) {
  float d = radius * 2;
  p.AddArc(r.X, r.Y, d, d, 180, 90);
  p.AddArc(r.X + r.Width - d, r.Y, d, d, 270, 90);
  p.AddArc(r.X + r.Width - d, r.Y + r.Height - d, d, d, 0, 90);
  p.AddArc(r.X, r.Y + r.Height - d, d, d, 90, 90);
  p.CloseFigure();
}

void Text(Gdiplus::Graphics& gr, const std::wstring& s, float size, bool bold, Gdiplus::Color c, Gdiplus::RectF r,
          Gdiplus::StringAlignment align = Gdiplus::StringAlignmentNear) {
  Gdiplus::Font font(g_family, S(size), bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
  Gdiplus::SolidBrush brush(c);
  Gdiplus::StringFormat f;
  f.SetAlignment(align);
  f.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  f.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  gr.DrawString(s.c_str(), -1, &font, r, &f, &brush);
}

void Layout(int w, int h) {
  float bw = S(150), bh = S(40), gap = S(12);
  float y = h - S(28) - bh;
  float x = w - S(32) - bw;
  for (int i = 0; i < 3; ++i) {
    g_buttons[i].r = {static_cast<LONG>(x - i * (bw + gap)), static_cast<LONG>(y), static_cast<LONG>(x - i * (bw + gap) + bw),
                      static_cast<LONG>(y + bh)};
  }
  g_closeBox = {static_cast<LONG>(w - S(46)), static_cast<LONG>(S(14)), static_cast<LONG>(w - S(16)), static_cast<LONG>(S(44))};
}

void SetButtons(Outcome o) {
  for (auto& b : g_buttons) b.visible = false;
  auto set = [](int i, int id, const wchar_t* label, bool primary) {
    g_buttons[i].id = id;
    g_buttons[i].label = label;
    g_buttons[i].primary = primary;
    g_buttons[i].visible = true;
  };
  if (o == kWorking) set(0, kBtnCancel, L"Cancel", false);
  else if (o == kFailed) { set(0, kBtnRetry, L"Try again", true); set(1, kBtnClose, L"Close", false); }
  else if (g_restart) { set(0, kBtnRestart, L"Restart now", true); set(1, kBtnLater, L"Later", false); }
  else { set(0, kBtnOpen, L"Open", true); set(1, kBtnClose, L"Close", false); }
}

// Runs this installer once more after the next restart, to finish what
// needed it (Windows' RunOnce, for this user). From a copy, so a download
// folder being cleaned does not lose it.
void FinishAfterRestart() {
  wchar_t self[MAX_PATH], local[MAX_PATH];
  GetModuleFileNameW(nullptr, self, MAX_PATH);
  SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, 0, local);
  std::wstring dir = std::wstring(local) + L"\\Vesopa\\Online";
  SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
  std::wstring copy = dir + L"\\" + PathName(self);
  if (_wcsicmp(copy.c_str(), self) != 0) CopyFileW(self, copy.c_str(), FALSE);
  std::wstring cmd = L"\"" + copy + L"\"";
  HKEY h;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\RunOnce", 0, nullptr, 0,
                      KEY_SET_VALUE, nullptr, &h, nullptr) == ERROR_SUCCESS) {
    std::wstring name = std::wstring(L"Vesopa ") + kAppKey + L" setup";
    RegSetValueExW(h, name.c_str(), 0, REG_SZ, reinterpret_cast<const BYTE*>(cmd.c_str()),
                   static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t)));
    RegCloseKey(h);
  }
  Log(L"will finish after the restart: " + copy);
}

bool RestartWindows() {
  HANDLE token;
  if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
    TOKEN_PRIVILEGES tp{};
    LookupPrivilegeValueW(nullptr, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid);
    tp.PrivilegeCount = 1;
    tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
    AdjustTokenPrivileges(token, FALSE, &tp, 0, nullptr, nullptr);
    CloseHandle(token);
  }
  return ExitWindowsEx(EWX_REBOOT, SHTDN_REASON_MAJOR_APPLICATION | SHTDN_REASON_MINOR_INSTALLATION | SHTDN_REASON_FLAG_PLANNED) != 0;
}

// Draws the whole window into `back` (w x h).
void Draw(Gdiplus::Bitmap& back, int w, int h) {
  Gdiplus::Graphics gr(&back);
  gr.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  gr.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
  gr.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
  gr.Clear(kInk);

  // The rectangle and its border.
  Gdiplus::GraphicsPath frame;
  RoundRect(frame, Gdiplus::RectF(S(1.5f), S(1.5f), w - S(3), h - S(3)), S(16));
  Gdiplus::Pen border(kLime, S(2));
  gr.DrawPath(&border, &frame);

  EnterCriticalSection(&g.lock);
  Step step = g.step;
  Outcome outcome = g.outcome;
  std::wstring headline = g.headline, detail = g.detail, note = g.note, summary = g.summary;
  double progress = g.progress;
  LeaveCriticalSection(&g.lock);

  // Close (x), top right.
  Gdiplus::Pen x(kMuted, S(1.6f));
  float cx = (g_closeBox.left + g_closeBox.right) / 2.0f, cy = (g_closeBox.top + g_closeBox.bottom) / 2.0f, k = S(6);
  gr.DrawLine(&x, cx - k, cy - k, cx + k, cy + k);
  gr.DrawLine(&x, cx - k, cy + k, cx + k, cy - k);

  // The wordmark, no icon.
  float top = S(40);
  if (g_wordmark) {
    float ww = S(200), wh = ww * g_wordmark->GetHeight() / g_wordmark->GetWidth();
    gr.DrawImage(g_wordmark, Gdiplus::RectF(S(40), top, ww, wh));
    top += wh;
  }
  Text(gr, kAppName, 15, false, kMuted, Gdiplus::RectF(S(40), top + S(8), w - S(80), S(24)));

  // Headline.
  Text(gr, headline, 26, true, kCream, Gdiplus::RectF(S(40), top + S(46), w - S(80), S(40)));

  // The four steps.
  const wchar_t* names[] = {L"Checking", L"Connecting", L"Downloading", L"Installing"};
  float sx = S(40), sy = top + S(100), sw = (w - S(80)) / 4.0f;
  for (int i = 0; i < 4; ++i) {
    bool done = step > i || outcome == kSucceeded || outcome == kUpToDate;
    bool now = step == i && outcome == kWorking;
    bool bad = step == i && outcome == kFailed;
    Gdiplus::Color dot = done ? kLime : now ? kLime : bad ? kWarn : kTrack;
    float r = S(9), dx = sx + i * sw, dy = sy;
    Gdiplus::SolidBrush fill(done ? kLime : kInk);
    Gdiplus::Pen ring(dot, S(2));
    gr.FillEllipse(&fill, dx, dy, r * 2, r * 2);
    gr.DrawEllipse(&ring, dx, dy, r * 2, r * 2);
    if (done) {
      Gdiplus::Pen tick(kInk, S(2.2f));
      gr.DrawLine(&tick, dx + S(5), dy + S(9.5f), dx + S(8), dy + S(12.5f));
      gr.DrawLine(&tick, dx + S(8), dy + S(12.5f), dx + S(13.5f), dy + S(6));
    } else if (now) {
      // A soft pulse in the dot.
      float a = 0.5f + 0.5f * std::sin(g_tick / 6.0f);
      Gdiplus::SolidBrush pulse(Gdiplus::Color(static_cast<BYTE>(90 + 140 * a), 0xA5, 0xC7, 0x15));
      gr.FillEllipse(&pulse, dx + S(5), dy + S(5), r * 2 - S(10), r * 2 - S(10));
    }
    if (i < 3) {
      Gdiplus::Pen line(done ? kLimeDeep : kTrack, S(2));
      gr.DrawLine(&line, dx + r * 2 + S(8), dy + r, dx + sw - S(8), dy + r);
    }
    Text(gr, names[i], 13, now || done, done || now ? kCream : kMuted, Gdiplus::RectF(dx - S(2), dy + S(24), sw, S(20)));
  }

  // Detail and the bar.
  float by = sy + S(72);
  Text(gr, detail, 13, false, outcome == kFailed ? kWarn : kMuted, Gdiplus::RectF(S(40), by, w - S(80), S(36)));
  float barY = by + S(42), barW = w - S(80), barH = S(8);
  Gdiplus::GraphicsPath track;
  RoundRect(track, Gdiplus::RectF(S(40), barY, barW, barH), barH / 2);
  Gdiplus::SolidBrush trackBrush(kTrack);
  gr.FillPath(&trackBrush, &track);
  gr.SetClip(&track);
  Gdiplus::SolidBrush lime(outcome == kFailed ? kWarn : kLime);
  if (progress >= 0) {
    gr.FillRectangle(&lime, S(40), barY, static_cast<float>(barW * std::min(1.0, progress)), barH);
  } else {
    float seg = barW * 0.28f;
    float pos = std::fmod(g_tick * S(7), barW + seg) - seg;
    gr.FillRectangle(&lime, S(40) + pos, barY, seg, barH);
  }
  gr.ResetClip();
  if (!summary.empty()) Text(gr, summary, 11.5f, false, kMuted, Gdiplus::RectF(S(40), barY + S(14), w - S(80), S(22)));
  if (!note.empty()) Text(gr, note, 12, false, kWarn, Gdiplus::RectF(S(40), barY + S(40), w - S(80), S(40)));

  // Buttons.
  for (int i = 0; i < 3; ++i) {
    const Button& b = g_buttons[i];
    if (!b.visible) continue;
    Gdiplus::RectF r(static_cast<float>(b.r.left), static_cast<float>(b.r.top), static_cast<float>(b.r.right - b.r.left),
                     static_cast<float>(b.r.bottom - b.r.top));
    Gdiplus::GraphicsPath p;
    RoundRect(p, r, r.Height / 2);
    bool hot = g_hot == i;
    if (b.primary) {
      Gdiplus::SolidBrush fill(hot ? Gdiplus::Color(255, 0xB8, 0xDA, 0x2A) : kLime);
      gr.FillPath(&fill, &p);
      Text(gr, b.label, 14, true, kInk, r, Gdiplus::StringAlignmentCenter);
    } else {
      Gdiplus::Pen pen(hot ? kCream : kMuted, S(1.4f));
      gr.DrawPath(&pen, &p);
      Text(gr, b.label, 14, true, kCream, r, Gdiplus::StringAlignmentCenter);
    }
  }
  Text(gr, L"Vesopa Software Ltd", 11, false, Gdiplus::Color(255, 0x5C, 0x60, 0x58),
       Gdiplus::RectF(S(40), static_cast<float>(g_buttons[0].r.top), S(220), S(40)));

}

void Paint(HWND hwnd, HDC hdc) {
  RECT rc;
  GetClientRect(hwnd, &rc);
  Gdiplus::Bitmap back(rc.right, rc.bottom, PixelFormat32bppPARGB);
  Draw(back, rc.right, rc.bottom);
  Gdiplus::Graphics screen(hdc);
  screen.DrawImage(&back, 0, 0);
}

// --render <folder>: the window at each stage, as PNGs, for checking the look
// without a screen (build machines, remote sessions).
int RenderStages(const std::wstring& folder) {
  CLSID png{};
  UINT n = 0, size = 0;
  Gdiplus::GetImageEncodersSize(&n, &size);
  std::vector<BYTE> buf(size);
  auto* enc = reinterpret_cast<Gdiplus::ImageCodecInfo*>(buf.data());
  Gdiplus::GetImageEncoders(n, size, enc);
  for (UINT i = 0; i < n; ++i)
    if (wcscmp(enc[i].MimeType, L"image/png") == 0) png = enc[i].Clsid;
  int w = static_cast<int>(S(620)), h = static_cast<int>(S(420));
  Layout(w, h);
  struct Stage { const wchar_t* file; Step step; Outcome o; const wchar_t* head; const wchar_t* detail; double p; const wchar_t* summary; const wchar_t* note; };
  std::wstring app = kAppName;
  Stage stages[] = {
      {L"1-checking.png", kChecking, kWorking, L"Checking this PC", L"Windows, space and what is already installed", -1, L"", L""},
      {L"2-connecting.png", kConnecting, kWorking, L"Connecting to Vesopa", L"admin.vesopa.com", -1, L"Checked 412 ms", L""},
      {L"3-downloading.png", kDownloading, kWorking, L"Downloading the update to 1.16.67", L"14.2 MB of 32.9 MB  ·  6.8 MB/s", 0.43, L"Checked 412 ms  ·  Connected 186 ms", L""},
      {L"4-installing.png", kInstalling, kWorking, L"Updating Vesopa EPOS", L"This takes a minute. Vesopa EPOS closes first if it is open.", -1, L"Checked 412 ms  ·  Connected 186 ms  ·  Downloaded 4.9 s  ·  Verified by Vesopa in 143 ms", L""},
      {L"5-done.png", kDone, kSucceeded, L"Vesopa EPOS is up to date", L"Version 1.16.67 (was 1.16.64)", 1, L"Checked 412 ms  ·  Connected 186 ms  ·  Downloaded 4.9 s  ·  Verified by Vesopa in 143 ms  ·  Installed 21.7 s  ·  Confirmed by Vesopa", L""},
      {L"7-restart.png", kDone, kSucceeded, L"Restart to finish", L"Version 1.16.67", 1, L"Checked 641 ms  ·  Connected 1.0 s  ·  Restart needed for the VC++ runtime", L"Windows needs a restart to finish the Visual C++ runtime. This installer finishes it by itself after the restart; Vesopa EPOS works meanwhile."},
      {L"6-failed.png", kConnecting, kFailed, L"Something stopped the install", L"No internet connection. Check this PC is online, then press Try again.", 0, L"Checked 412 ms", L""},
  };
  for (auto& st : stages) {
    EnterCriticalSection(&g.lock);
    g.step = st.step; g.outcome = st.o; g.headline = st.head; g.detail = st.detail; g.progress = st.p;
    g.summary = st.summary; g.note = st.note;
    LeaveCriticalSection(&g.lock);
    g_tick = 20;
    g_restart = wcscmp(st.file, L"7-restart.png") == 0;
    SetButtons(st.o);
    Gdiplus::Bitmap back(w, h, PixelFormat32bppPARGB);
    Draw(back, w, h);
    back.Save((folder + L"\\" + st.file).c_str(), &png, nullptr);
  }
  return 0;
}

void OpenApp() {
  EnterCriticalSection(&g.lock);
  std::wstring dir = g.installDir;
  LeaveCriticalSection(&g.lock);
  if (dir.empty()) return;
  if (dir.back() != L'\\') dir += L'\\';
  std::wstring exe = dir + (kIsTill && GetFileAttributesW((dir + L"vesopa_start.exe").c_str()) != INVALID_FILE_ATTRIBUTES
                                ? std::wstring(L"vesopa_start.exe")
                                : std::wstring(kAppExe));
  ShellExecuteW(nullptr, L"open", exe.c_str(), nullptr, dir.c_str(), SW_SHOWNORMAL);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_CREATE:
      SetTimer(hwnd, 1, 33, nullptr);
      return 0;
    case WM_TIMER: {
      ++g_tick;
      EnterCriticalSection(&g.lock);
      Outcome o = g.outcome;
      LeaveCriticalSection(&g.lock);
      SetButtons(o);
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    }
    case WM_SIZE:
      Layout(LOWORD(lp), HIWORD(lp));
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = BeginPaint(hwnd, &ps);
      Paint(hwnd, hdc);
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_NCHITTEST: {
      POINT p{static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
      ScreenToClient(hwnd, &p);
      if (PtInRect(&g_closeBox, p)) return HTCLIENT;
      for (auto& b : g_buttons)
        if (b.visible && PtInRect(&b.r, p)) return HTCLIENT;
      return HTCAPTION;  // drag anywhere else
    }
    case WM_MOUSEMOVE: {
      POINT p{static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
      int hot = -1;
      for (int i = 0; i < 3; ++i)
        if (g_buttons[i].visible && PtInRect(&g_buttons[i].r, p)) hot = i;
      g_hot = hot;
      SetCursor(LoadCursor(nullptr, hot >= 0 || PtInRect(&g_closeBox, p) ? IDC_HAND : IDC_ARROW));
      return 0;
    }
    case WM_LBUTTONUP: {
      POINT p{static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
      if (PtInRect(&g_closeBox, p)) {
        PostMessageW(hwnd, WM_CLOSE, 0, 0);
        return 0;
      }
      for (auto& b : g_buttons) {
        if (!b.visible || !PtInRect(&b.r, p)) continue;
        if (b.id == kBtnCancel || b.id == kBtnClose) PostMessageW(hwnd, WM_CLOSE, 0, 0);
        if (b.id == kBtnRetry) Start();
        if (b.id == kBtnOpen) {
          OpenApp();
          PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }
        if (b.id == kBtnRestart || b.id == kBtnLater) {
          FinishAfterRestart();
          if (b.id == kBtnRestart && !RestartWindows()) {
            MessageBoxW(hwnd, L"Windows did not restart. Restart it from the Start menu; this finishes by itself afterwards.", kAppName, MB_ICONINFORMATION);
          }
          PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }
      }
      return 0;
    }
    case WM_CLOSE: {
      EnterCriticalSection(&g.lock);
      bool installing = g.outcome == kWorking && g.step == kInstalling;
      LeaveCriticalSection(&g.lock);
      if (installing) {
        // Never leave a half-run setup: it finishes on its own in a moment.
        MessageBoxW(hwnd, L"Installing now. This window closes by itself when it is done.", kAppName, MB_ICONINFORMATION);
        return 0;
      }
      g_cancel = true;
      DestroyWindow(hwnd);
      return 0;
    }
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

}  // namespace

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE, PWSTR, int show) {
  int argc = 0;
  wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (argc >= 2 && wcscmp(argv[1], L"--admin-extras") == 0) return AdminExtras(argc, argv);

  InitializeCriticalSection(&g.lock);
  g_log = TempDir() + std::wstring(kAppKey) + L"-online-install.log";
  Log(std::wstring(L"online installer for ") + kAppName);

  // Crisp at any scaling (Windows 10 1607+).
  using SetDpiCtx = BOOL(WINAPI*)(HANDLE);
  if (auto fn = reinterpret_cast<SetDpiCtx>(GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetProcessDpiAwarenessContext")))
    fn(reinterpret_cast<HANDLE>(-4) /* PER_MONITOR_AWARE_V2 */);
  else
    SetProcessDPIAware();

  Gdiplus::GdiplusStartupInput gsi;
  ULONG_PTR token;
  Gdiplus::GdiplusStartup(&token, &gsi, nullptr);
  LoadFonts();
  g_wordmark = PngResource(IDR_WORDMARK);
  if (argc >= 3 && wcscmp(argv[1], L"--render") == 0) {
    g_scale = 2.0f;
    int r = RenderStages(argv[2]);
    Gdiplus::GdiplusShutdown(token);
    return r;
  }

  WNDCLASSEXW wc{sizeof(wc)};
  wc.style = CS_DROPSHADOW;
  wc.lpfnWndProc = WndProc;
  wc.hInstance = inst;
  wc.hIcon = LoadIconW(inst, MAKEINTRESOURCEW(IDI_APP));
  wc.hIconSm = wc.hIcon;
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  wc.lpszClassName = L"VesopaOnlineInstaller";
  RegisterClassExW(&wc);

  HDC screen = GetDC(nullptr);
  g_scale = GetDeviceCaps(screen, LOGPIXELSX) / 96.0f;
  ReleaseDC(nullptr, screen);
  int w = static_cast<int>(S(620)), h = static_cast<int>(S(420));
  RECT work;
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  int x = work.left + (work.right - work.left - w) / 2, y = work.top + (work.bottom - work.top - h) / 2;
  std::wstring title = std::wstring(kAppName) + L" Setup";
  g_hwnd = CreateWindowExW(WS_EX_APPWINDOW, wc.lpszClassName, title.c_str(), WS_POPUP | WS_MINIMIZEBOX, x, y, w, h,
                           nullptr, nullptr, inst, nullptr);
  HRGN rgn = CreateRoundRectRgn(0, 0, w + 1, h + 1, static_cast<int>(S(32)), static_cast<int>(S(32)));
  SetWindowRgn(g_hwnd, rgn, FALSE);
  Layout(w, h);
  SetButtons(kWorking);
  ShowWindow(g_hwnd, show);
  UpdateWindow(g_hwnd);
  Start();

  MSG m;
  while (GetMessageW(&m, nullptr, 0, 0)) {
    TranslateMessage(&m);
    DispatchMessageW(&m);
  }
  g_cancel = true;
  if (g_worker) WaitForSingleObject(g_worker, 3000);
  Gdiplus::GdiplusShutdown(token);
  return 0;
}
