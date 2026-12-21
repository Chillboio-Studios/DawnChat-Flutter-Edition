#ifdef _WIN32

#include "application_loopback_capturer.h"

#include <audiopolicy.h>
#include <avrt.h>
#include <chrono>
#include <cstring>
#include <cwctype>
#include <fstream>
#include <iostream>
#include <mmdeviceapi.h>
#include <roapi.h>
#include <timeapi.h>

// ---------------------------------------------------------------------------
// ApplicationLoopbackAudio API types
// These structs were introduced in Windows SDK 10.0.20348.0.  We define them
// here so the file compiles against older SDKs as well; the feature is
// detected at runtime via a probe activation attempt. Despite the SDK
// documentation's minimum-version note, the API is present in consumer
// Windows 10 starting with version 2004 (build 19041) — the same mechanism
// OBS Studio's win-capture-audio uses.
// ---------------------------------------------------------------------------
#ifndef AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK

typedef enum AUDIOCLIENT_ACTIVATION_TYPE {
  AUDIOCLIENT_ACTIVATION_TYPE_DEFAULT = 0,
  AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK = 1,
} AUDIOCLIENT_ACTIVATION_TYPE;

typedef enum PROCESS_LOOPBACK_MODE {
  PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE = 0,
  PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE = 1,
} PROCESS_LOOPBACK_MODE;

typedef struct AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS {
  DWORD TargetProcessId;
  PROCESS_LOOPBACK_MODE ProcessLoopbackMode;
} AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS;

typedef struct AUDIOCLIENT_ACTIVATION_PARAMS {
  AUDIOCLIENT_ACTIVATION_TYPE ActivationType;
  union {
    AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS ProcessLoopbackParams;
  };
} AUDIOCLIENT_ACTIVATION_PARAMS;

// Special device string that routes to the system render mix.
#define VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK L"VAD\\Process_Loopback"

#endif  // AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK

namespace flutter_webrtc_plugin {

namespace {

struct HandleDeleter {
  void operator()(HANDLE h) const { CloseHandle(h); }
};
using UniqueHandle = std::unique_ptr<std::remove_pointer_t<HANDLE>, HandleDeleter>;

// COM completion handler for ActivateAudioInterfaceAsync.
class ActivationCompletionHandler
    : public IActivateAudioInterfaceCompletionHandler {
 public:
  UniqueHandle event_{CreateEvent(nullptr, FALSE, FALSE, nullptr)};
  IAudioClient* client_ = nullptr;
  HRESULT activation_result_ = E_FAIL;

  HRESULT STDMETHODCALLTYPE ActivateCompleted(
      IActivateAudioInterfaceAsyncOperation* op) override {
    IUnknown* unk = nullptr;
    op->GetActivateResult(&activation_result_, &unk);
    if (SUCCEEDED(activation_result_) && unk) {
      unk->QueryInterface(IID_PPV_ARGS(&client_));
      unk->Release();
    }
    if (event_) SetEvent(event_.get());
    return S_OK;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return InterlockedIncrement(&ref_);
  }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG r = InterlockedDecrement(&ref_);
    if (r == 0) delete this;
    return r;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppv) override {
    // IAgileObject = {94ea2b94-e9cc-49e0-c0ff-ee64ca8f5b90}
    // ActivateAudioInterfaceAsync QI's for IAgileObject and returns
    // RO_E_WRONG_THREAD if the handler doesn't claim to be agile.
    static const GUID kIAgileObject = {
        0x94ea2b94, 0xe9cc, 0x49e0,
        {0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90}};
    if (riid == IID_IUnknown ||
        riid == __uuidof(IActivateAudioInterfaceCompletionHandler) ||
        riid == kIAgileObject) {
      *ppv = static_cast<IActivateAudioInterfaceCompletionHandler*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

 private:
  volatile ULONG ref_ = 1;
};

// The engine mix format of the default render endpoint — the format every
// process-loopback stream on that endpoint arrives in.
WAVEFORMATEX* GetDefaultRenderMixFormat() {
  WAVEFORMATEX* fmt = nullptr;
  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* client = nullptr;

  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
  if (SUCCEEDED(hr)) {
    hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
  }
  if (SUCCEEDED(hr)) {
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(&client));
  }
  if (SUCCEEDED(hr)) {
    hr = client->GetMixFormat(&fmt);
  }

  if (client) client->Release();
  if (device) device->Release();
  if (enumerator) enumerator->Release();
  return fmt;
}

// One-shot capability probe: can this machine activate process loopback at
// all? Pre-2004 Windows 10 lacks the API entirely, and some virtual audio
// drivers break activation system-wide — in both cases multi-process capture
// can never work, and the caller must fall back rather than capture silence.
// Activates EXCLUDE-self (harmless — captures everything EXCEPT nothing) and
// releases the client immediately. Runs on a throwaway MTA worker because
// activation is apartment-sensitive and the calling thread's COM state is
// unknown.
bool ProbeProcessLoopbackSupport() {
  struct Result {
    bool ok = false;
  } result;
  HANDLE done = CreateEvent(nullptr, FALSE, FALSE, nullptr);
  std::thread worker([&result, done]() {
    RoInitialize(RO_INIT_MULTITHREADED);
    auto* handler = new ActivationCompletionHandler();

    AUDIOCLIENT_ACTIVATION_PARAMS ap = {};
    ap.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    ap.ProcessLoopbackParams.TargetProcessId = GetCurrentProcessId();
    ap.ProcessLoopbackParams.ProcessLoopbackMode =
        PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE;

    PROPVARIANT pv;
    PropVariantInit(&pv);
    pv.vt = VT_BLOB;
    pv.blob.cbSize = sizeof(ap);
    pv.blob.pBlobData = reinterpret_cast<BYTE*>(&ap);

    IActivateAudioInterfaceAsyncOperation* async_op = nullptr;
    HRESULT hr = ActivateAudioInterfaceAsync(
        VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient), &pv,
        handler, &async_op);
    if (SUCCEEDED(hr)) {
      WaitForSingleObject(handler->event_.get(), 1500);
      if (async_op) async_op->Release();
      if (SUCCEEDED(handler->activation_result_) && handler->client_) {
        handler->client_->Release();
        result.ok = true;
      }
    }
    handler->Release();
    RoUninitialize();
    SetEvent(done);
  });
  WaitForSingleObject(done, 3000);
  CloseHandle(done);
  worker.join();
  return result.ok;
}

}  // namespace

// ---------------------------------------------------------------------------
// Exclusion list
// ---------------------------------------------------------------------------

std::set<std::wstring> ApplicationLoopbackCapturer::LoadExclusionList() {
  // Built-in defaults: DawnChat itself plus the Voicemeeter/Voicemod mixer
  // family. Mixer processes re-render the call audio as their own streams,
  // which per-process capture cannot otherwise distinguish from genuine
  // desktop audio — capturing them echoes the call back to everyone.
  std::set<std::wstring> out = {
      L"dawnchat.exe",
      L"voicemeeter.exe",
      L"voicemeeter_x64.exe",
      L"voicemeeter8.exe",
      L"voicemeeter8x64.exe",
      L"voicemeeterpro.exe",
      L"voicemeeterpro_x64.exe",
      L"voicemod.exe",
      L"voicemoddesktop.exe",
  };

  // share-audio-exclusions.txt next to the executable: one exe name per
  // line, case-insensitive, '#' comments. Extends (never shrinks) the list.
  wchar_t module_path[MAX_PATH] = {};
  if (GetModuleFileNameW(nullptr, module_path, MAX_PATH) != 0) {
    std::wstring path(module_path);
    const size_t slash = path.find_last_of(L"\\/");
    if (slash != std::wstring::npos) {
      path = path.substr(0, slash + 1) + L"share-audio-exclusions.txt";
      std::ifstream file(path);
      if (file.is_open()) {
        std::string line;
        while (std::getline(file, line)) {
          const size_t hash = line.find('#');
          if (hash != std::string::npos) line = line.substr(0, hash);
          const size_t first = line.find_first_not_of(" \t\r\n");
          if (first == std::string::npos) continue;
          const size_t last = line.find_last_not_of(" \t\r\n");
          line = line.substr(first, last - first + 1);
          std::wstring wide(line.begin(), line.end());
          for (auto& c : wide) c = static_cast<wchar_t>(towlower(c));
          if (!wide.empty()) out.insert(wide);
        }
      }
    }
  }
  return out;
}

std::wstring ApplicationLoopbackCapturer::ProcessExeName(DWORD pid) {
  HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!proc) return L"";
  wchar_t path[MAX_PATH] = {};
  DWORD size = MAX_PATH;
  std::wstring name;
  if (QueryFullProcessImageNameW(proc, 0, path, &size) != 0) {
    const wchar_t* base = wcsrchr(path, L'\\');
    name = base ? base + 1 : path;
    for (auto& c : name) c = static_cast<wchar_t>(towlower(c));
  }
  CloseHandle(proc);
  return name;
}

// Enumerates audio sessions across ALL active render endpoints, not just the
// default device. Per-app output routing (Windows sound settings, virtual
// cables, Voicemeeter inputs) can send an application's audio to any endpoint,
// and its session only enumerates on the endpoint it renders to — an app like
// Spotify routed to a virtual cable is invisible on the default device.
// Process-loopback capture itself is endpoint-independent (verified: a pid
// rendering to a non-default endpoint captures fine), so discovery is the
// only place endpoint routing matters.
std::vector<DWORD> ApplicationLoopbackCapturer::EnumerateAudioSessionPids() {
  std::vector<DWORD> pids;
  IMMDeviceEnumerator* enumerator = nullptr;

  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
  if (FAILED(hr)) return pids;

  IMMDeviceCollection* collection = nullptr;
  hr = enumerator->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &collection);
  if (FAILED(hr) || !collection) {
    enumerator->Release();
    return pids;
  }

  UINT endpoint_count = 0;
  collection->GetCount(&endpoint_count);
  for (UINT e = 0; e < endpoint_count; ++e) {
    IMMDevice* device = nullptr;
    if (FAILED(collection->Item(e, &device)) || !device) continue;

    IAudioSessionManager2* manager = nullptr;
    hr = device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(&manager));
    if (FAILED(hr) || !manager) {
      device->Release();
      continue;
    }
    IAudioSessionEnumerator* session_enum = nullptr;
    hr = manager->GetSessionEnumerator(&session_enum);
    if (FAILED(hr) || !session_enum) {
      manager->Release();
      device->Release();
      continue;
    }

    int count = 0;
    session_enum->GetCount(&count);
    for (int i = 0; i < count; ++i) {
      IAudioSessionControl* control = nullptr;
      if (FAILED(session_enum->GetSession(i, &control)) || !control) continue;
      IAudioSessionControl2* control2 = nullptr;
      if (SUCCEEDED(control->QueryInterface(IID_PPV_ARGS(&control2))) &&
          control2) {
        DWORD pid = 0;
        if (SUCCEEDED(control2->GetProcessId(&pid)) && pid != 0) {
          AudioSessionState state = AudioSessionStateInactive;
          control2->GetState(&state);
          if (state != AudioSessionStateInactive) {
            bool dup = false;
            for (DWORD existing : pids) dup = dup || (existing == pid);
            if (!dup) pids.push_back(pid);
          }
        }
        control2->Release();
      }
      control->Release();
    }

    session_enum->Release();
    manager->Release();
    device->Release();
  }

  collection->Release();
  enumerator->Release();
  return pids;
}

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------

ApplicationLoopbackCapturer::ApplicationLoopbackCapturer() = default;

ApplicationLoopbackCapturer::~ApplicationLoopbackCapturer() {
  Stop();
}

bool ApplicationLoopbackCapturer::Start(scoped_refptr<RTCAudioSource> source) {
  if (running_) return true;
  source_ = source;

  multi_mode_ = (target_pid_ == 0);
  if (multi_mode_ && StartMultiCapture()) {
    return true;
  }
  if (multi_mode_) {
    std::cerr << "[LoopbackCapturer] Multi-process capture unavailable, "
                 "falling back to single-client capture.\n";
    multi_mode_ = false;
  }

  audio_client_ = TryInitApplicationLoopback();
  if (!audio_client_) {
    std::cerr << "[LoopbackCapturer] Process loopback init failed, trying "
                 "legacy endpoint loopback.\n";
    audio_client_ = TryInitLegacyEndpointLoopback();
  }
  if (!audio_client_) {
    std::cerr << "[LoopbackCapturer] All loopback init attempts failed.\n";
    return false;
  }

  buffer_ready_event_ = CreateEvent(nullptr, FALSE, FALSE, nullptr);
  if (!buffer_ready_event_) {
    audio_client_->Release();
    audio_client_ = nullptr;
    return false;
  }

  HRESULT hr = audio_client_->SetEventHandle(buffer_ready_event_);
  if (FAILED(hr)) {
    audio_client_->Release();
    audio_client_ = nullptr;
    CloseHandle(buffer_ready_event_);
    buffer_ready_event_ = nullptr;
    return false;
  }

  hr = audio_client_->GetService(IID_PPV_ARGS(&capture_client_));
  if (FAILED(hr) || !capture_client_) {
    audio_client_->Release();
    audio_client_ = nullptr;
    CloseHandle(buffer_ready_event_);
    buffer_ready_event_ = nullptr;
    return false;
  }

  hr = audio_client_->Start();
  if (FAILED(hr)) {
    capture_client_->Release();
    capture_client_ = nullptr;
    audio_client_->Release();
    audio_client_ = nullptr;
    CloseHandle(buffer_ready_event_);
    buffer_ready_event_ = nullptr;
    return false;
  }

  running_ = true;

  cached_sample_rate_ = static_cast<int>(mix_format_->nSamplesPerSec);
  cached_out_channels_ = 1;
  const size_t frames_per_10ms = static_cast<size_t>(cached_sample_rate_) / 100;
  ring_capacity_frames_ = 50 * frames_per_10ms;  // 500 ms headroom
  ring_buf_.assign(ring_capacity_frames_ * cached_out_channels_, int16_t{0});
  ring_write_frame_ = 0;
  ring_read_frame_ = 0;
  ring_frames_avail_ = 0;

  capture_thread_ = std::thread(&ApplicationLoopbackCapturer::CaptureThread, this);
  feeder_thread_ = std::thread(&ApplicationLoopbackCapturer::FeederThread, this);
  return true;
}

void ApplicationLoopbackCapturer::Stop() {
  if (!running_) return;
  running_ = false;

  if (buffer_ready_event_) {
    SetEvent(buffer_ready_event_);
  }
  if (capture_thread_.joinable()) {
    capture_thread_.join();
  }
  if (feeder_thread_.joinable()) {
    feeder_thread_.join();
  }

  if (multi_mode_) {
    StopMultiCapture();
    multi_mode_ = false;
  }
  if (audio_client_) {
    audio_client_->Stop();
    audio_client_->Release();
    audio_client_ = nullptr;
  }
  if (capture_client_) {
    capture_client_->Release();
    capture_client_ = nullptr;
  }
  if (mix_format_) {
    CoTaskMemFree(mix_format_);
    mix_format_ = nullptr;
  }
  if (buffer_ready_event_) {
    CloseHandle(buffer_ready_event_);
    buffer_ready_event_ = nullptr;
  }
  source_ = nullptr;
}

// ---------------------------------------------------------------------------
// Single-client activation (window shares / fallback)
// ---------------------------------------------------------------------------

IAudioClient* ApplicationLoopbackCapturer::TryInitApplicationLoopback() {
  struct Result {
    IAudioClient* client = nullptr;
    WAVEFORMATEX* fmt = nullptr;
  };
  Result result;
  HANDLE done_event = CreateEvent(nullptr, FALSE, FALSE, nullptr);

  std::thread worker([&result, done_event, this]() {
    RoInitialize(RO_INIT_MULTITHREADED);

    auto* handler = new ActivationCompletionHandler();

    AUDIOCLIENT_ACTIVATION_PARAMS ap = {};
    ap.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    ap.ProcessLoopbackParams.TargetProcessId =
        (target_pid_ != 0) ? target_pid_ : GetCurrentProcessId();
    ap.ProcessLoopbackParams.ProcessLoopbackMode =
        (target_pid_ != 0)
            ? PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE
            : PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE;

    PROPVARIANT pv;
    PropVariantInit(&pv);
    pv.vt = VT_BLOB;
    pv.blob.cbSize = sizeof(ap);
    pv.blob.pBlobData = reinterpret_cast<BYTE*>(&ap);

    IActivateAudioInterfaceAsyncOperation* async_op = nullptr;
    HRESULT hr = ActivateAudioInterfaceAsync(
        VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient), &pv,
        handler, &async_op);

    if (FAILED(hr)) {
      std::cerr << "[LoopbackCapturer] ActivateAudioInterfaceAsync failed: 0x"
                << std::hex << hr << "\n";
    } else {
      WaitForSingleObject(handler->event_.get(), 4000);
      if (async_op) async_op->Release();

      if (SUCCEEDED(handler->activation_result_) && handler->client_) {
        WAVEFORMATEX* fmt = GetDefaultRenderMixFormat();
        if (fmt) {
          hr = handler->client_->Initialize(
              AUDCLNT_SHAREMODE_SHARED,
              AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
              0, 0, fmt, nullptr);
          if (SUCCEEDED(hr)) {
            result.client = handler->client_;
            result.fmt = fmt;
          } else {
            std::cerr << "[LoopbackCapturer] IAudioClient::Initialize failed: 0x"
                      << std::hex << hr << "\n";
            CoTaskMemFree(fmt);
            handler->client_->Release();
          }
        } else {
          handler->client_->Release();
        }
      } else {
        std::cerr << "[LoopbackCapturer] Activation completed with error: 0x"
                  << std::hex << handler->activation_result_ << "\n";
      }
    }

    handler->Release();
    RoUninitialize();
    SetEvent(done_event);
  });

  WaitForSingleObject(done_event, 5000);
  CloseHandle(done_event);
  worker.join();

  if (!result.client) return nullptr;
  mix_format_ = result.fmt;
  return result.client;
}

IAudioClient* ApplicationLoopbackCapturer::TryInitLegacyEndpointLoopback() {
  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* client = nullptr;
  WAVEFORMATEX* fmt = nullptr;

  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
  if (FAILED(hr)) return nullptr;

  hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
  if (FAILED(hr)) {
    enumerator->Release();
    return nullptr;
  }

  hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                        reinterpret_cast<void**>(&client));
  if (FAILED(hr)) {
    device->Release();
    enumerator->Release();
    return nullptr;
  }

  hr = client->GetMixFormat(&fmt);
  if (FAILED(hr) || !fmt) {
    client->Release();
    device->Release();
    enumerator->Release();
    return nullptr;
  }

  hr = client->Initialize(
      AUDCLNT_SHAREMODE_SHARED,
      AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
      0, 0, fmt, nullptr);

  device->Release();
  enumerator->Release();

  if (FAILED(hr)) {
    CoTaskMemFree(fmt);
    client->Release();
    return nullptr;
  }

  mix_format_ = fmt;
  return client;
}

// ---------------------------------------------------------------------------
// Multi-process additive capture (screen shares)
// ---------------------------------------------------------------------------

bool ApplicationLoopbackCapturer::ActivateSessionClient(DWORD pid,
                                                        SessionCapture& out) {
  auto* handler = new ActivationCompletionHandler();

  AUDIOCLIENT_ACTIVATION_PARAMS ap = {};
  ap.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
  ap.ProcessLoopbackParams.TargetProcessId = pid;
  ap.ProcessLoopbackParams.ProcessLoopbackMode =
      PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;

  PROPVARIANT pv;
  PropVariantInit(&pv);
  pv.vt = VT_BLOB;
  pv.blob.cbSize = sizeof(ap);
  pv.blob.pBlobData = reinterpret_cast<BYTE*>(&ap);

  IActivateAudioInterfaceAsyncOperation* async_op = nullptr;
  HRESULT hr = ActivateAudioInterfaceAsync(
      VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient), &pv,
      handler, &async_op);
  if (FAILED(hr)) {
    handler->Release();
    return false;
  }

  // 750 ms bound: healthy activation completes in single-digit milliseconds,
  // so a long wait only ever stretches a failure into a bigger mixing stall.
  WaitForSingleObject(handler->event_.get(), 750);
  if (async_op) async_op->Release();

  if (FAILED(handler->activation_result_) || !handler->client_) {
    handler->Release();
    return false;
  }

  IAudioClient* client = handler->client_;
  handler->Release();

  // No EVENTCALLBACK here — the multi capture thread polls every client.
  hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK,
                          0, 0, mix_format_, nullptr);
  if (FAILED(hr)) {
    client->Release();
    return false;
  }

  IAudioCaptureClient* capture = nullptr;
  hr = client->GetService(IID_PPV_ARGS(&capture));
  if (FAILED(hr) || !capture) {
    client->Release();
    return false;
  }

  hr = client->Start();
  if (FAILED(hr)) {
    capture->Release();
    client->Release();
    return false;
  }

  out.client = client;
  out.capture = capture;
  out.pid = pid;
  out.capacity_frames = mix_format_->nSamplesPerSec / 4;  // 250 ms ring
  out.ring.assign(out.capacity_frames * 2, 0.0f);
  out.write_frame = out.read_frame = out.avail_frames = 0;
  return true;
}

bool ApplicationLoopbackCapturer::StartMultiCapture() {
  // Capability probe first: if the OS refuses process-loopback activation
  // outright, no amount of retrying per-session will ever capture anything —
  // fail fast so the caller falls back to single-client capture.
  if (!ProbeProcessLoopbackSupport()) {
    std::cerr << "[LoopbackCapturer] Process loopback unsupported on this "
                 "system — multi-process capture disabled.\n";
    return false;
  }

  mix_format_ = GetDefaultRenderMixFormat();
  if (!mix_format_) return false;

  multi_is_float_ = (mix_format_->wFormatTag == WAVE_FORMAT_IEEE_FLOAT);
  if (mix_format_->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
    auto* ext = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(mix_format_);
    static const GUID kSubtypeFloat = {
        0x00000003, 0x0000, 0x0010,
        {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
    multi_is_float_ = (ext->SubFormat == kSubtypeFloat);
  }
  multi_bits_ = mix_format_->wBitsPerSample;
  multi_in_channels_ = mix_format_->nChannels;

  cached_sample_rate_ = static_cast<int>(mix_format_->nSamplesPerSec);
  cached_out_channels_ = 1;
  const size_t frames_per_10ms = static_cast<size_t>(cached_sample_rate_) / 100;
  ring_capacity_frames_ = 50 * frames_per_10ms;  // 500 ms headroom
  ring_buf_.assign(ring_capacity_frames_ * cached_out_channels_, int16_t{0});
  ring_write_frame_ = 0;
  ring_read_frame_ = 0;
  ring_frames_avail_ = 0;

  // Snapshot the exclusion list fresh for this share — file edits apply to
  // the next share without restarting the app.
  exclusions_ = LoadExclusionList();
  activation_failures_.clear();

  // Initial session activation happens on a one-shot MTA worker so Start()
  // stays off the calling thread's COM apartment.
  int attempted = 0;
  int activated = 0;
  std::thread worker([this, &attempted, &activated]() {
    RoInitialize(RO_INIT_MULTITHREADED);
    const DWORD self = GetCurrentProcessId();

    for (DWORD pid : EnumerateAudioSessionPids()) {
      if (pid == self) continue;
      if (exclusions_.count(ProcessExeName(pid)) != 0) continue;

      ++attempted;
      auto entry = std::make_unique<SessionCapture>();
      if (ActivateSessionClient(pid, *entry)) {
        ++activated;
        std::lock_guard<std::mutex> lock(sessions_mutex_);
        sessions_.push_back(std::move(entry));
      }
    }
    RoUninitialize();
  });
  worker.join();

  // If applications ARE playing audio but every single activation was
  // refused, process loopback is broken on this machine (some virtual
  // audio drivers) — report failure so the caller falls back to the
  // single-client chain, which at worst yields echo-prone audio instead
  // of certain silence. Zero active sessions is NOT a failure: apps may
  // simply not be producing sound yet, and discovery is dynamic.
  if (attempted > 0 && activated == 0) {
    std::cerr << "[LoopbackCapturer] All " << attempted
              << " process-loopback activations refused by the OS.\n";
    return false;
  }

  std::cerr << "[LoopbackCapturer] Multi-process capture started: " << activated
            << "/" << attempted << " sessions activated initially, mix "
            << cached_sample_rate_ << " Hz, " << multi_in_channels_ << " ch, "
            << multi_bits_ << " bits, float=" << (multi_is_float_ ? 1 : 0)
            << ".\n";

  running_ = true;
  capture_thread_ =
      std::thread(&ApplicationLoopbackCapturer::CaptureThreadMulti, this);
  feeder_thread_ = std::thread(&ApplicationLoopbackCapturer::FeederThread, this);
  return true;
}

void ApplicationLoopbackCapturer::StopMultiCapture() {
  std::lock_guard<std::mutex> lock(sessions_mutex_);
  for (auto& s : sessions_) {
    if (s->client) {
      s->client->Stop();
      s->client->Release();
    }
    if (s->capture) {
      s->capture->Release();
    }
  }
  sessions_.clear();
}

void ApplicationLoopbackCapturer::PushRingFrame(int16_t v) {
  if (ring_frames_avail_ >= ring_capacity_frames_) {
    ring_read_frame_ = (ring_read_frame_ + 1) % ring_capacity_frames_;
    --ring_frames_avail_;
  }
  ring_buf_[ring_write_frame_ * cached_out_channels_] = v;
  ring_write_frame_ = (ring_write_frame_ + 1) % ring_capacity_frames_;
  ++ring_frames_avail_;
}

void ApplicationLoopbackCapturer::DrainSession(SessionCapture& s) {
  const size_t bytes_per_sample = static_cast<size_t>(multi_bits_) / 8;
  UINT32 packet_size = 0;

  auto read_sample = [&](const BYTE* p) -> float {
    if (multi_is_float_ && multi_bits_ == 32)
      return *reinterpret_cast<const float*>(p);
    if (!multi_is_float_ && multi_bits_ == 32)
      return static_cast<float>(*reinterpret_cast<const INT32*>(p) / 2147483648.0);
    if (!multi_is_float_ && multi_bits_ == 16)
      return static_cast<float>(*reinterpret_cast<const int16_t*>(p) / 32768.0);
    if (!multi_is_float_ && multi_bits_ == 24) {
      INT32 v = static_cast<INT32>(p[0] | (p[1] << 8) | (p[2] << 16));
      if (v & 0x00800000) v |= static_cast<INT32>(0xFF000000);
      return static_cast<float>(v / 8388608.0);
    }
    return 0.0f;
  };

  while (SUCCEEDED(s.capture->GetNextPacketSize(&packet_size)) &&
         packet_size > 0) {
    BYTE* data = nullptr;
    UINT32 num_frames = 0;
    DWORD flags = 0;

    HRESULT hr = s.capture->GetBuffer(&data, &num_frames, &flags, nullptr, nullptr);
    if (FAILED(hr)) break;

    if (num_frames > 0 && (flags & AUDCLNT_BUFFERFLAGS_SILENT) == 0) {
      for (size_t f = 0; f < num_frames; ++f) {
        const BYTE* frame_ptr = data + (f * multi_in_channels_ * bytes_per_sample);
        const float left = read_sample(frame_ptr);
        const float right = (multi_in_channels_ > 1)
            ? read_sample(frame_ptr + bytes_per_sample)
            : left;

        if (s.avail_frames >= s.capacity_frames) {
          s.read_frame = (s.read_frame + 1) % s.capacity_frames;
          --s.avail_frames;
        }
        s.ring[s.write_frame * 2] = left;
        s.ring[s.write_frame * 2 + 1] = right;
        s.write_frame = (s.write_frame + 1) % s.capacity_frames;
        ++s.avail_frames;
      }
    }
    s.capture->ReleaseBuffer(num_frames);
  }
}

void ApplicationLoopbackCapturer::CaptureThreadMulti() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  RoInitialize(RO_INIT_MULTITHREADED);

  DWORD task_index = 0;
  HANDLE task = AvSetMmThreadCharacteristicsW(L"Audio", &task_index);

  const int sample_rate = cached_sample_rate_;
  const auto start = std::chrono::steady_clock::now();
  int64_t produced_frames = 0;
  int refresh_counter = 0;
  // Diagnostics: peak mixed amplitude since last report, reported every 5 s.
  float diag_peak = 0.0f;
  int diag_ticks = 0;

  // Scratch buffer for one pass of mixed frames — batching avoids taking
  // both mutexes per frame (thousands of times a second at 48 kHz).
  std::vector<int16_t> mix_batch;
  mix_batch.reserve(static_cast<size_t>(sample_rate) / 10);

  while (running_) {
    // Refresh session membership every ~1.5 s (300 * 5 ms): pick up
    // processes that started playing audio, drop ones that stopped.
    if (++refresh_counter >= 300) {
      refresh_counter = 0;
      std::vector<DWORD> live = EnumerateAudioSessionPids();
      std::lock_guard<std::mutex> lock(sessions_mutex_);

      for (auto it = sessions_.begin(); it != sessions_.end();) {
        bool still_live = false;
        for (DWORD pid : live) still_live = still_live || (pid == (*it)->pid);
        if (!still_live) {
          if ((*it)->client) {
            (*it)->client->Stop();
            (*it)->client->Release();
          }
          if ((*it)->capture) (*it)->capture->Release();
          it = sessions_.erase(it);
        } else {
          ++it;
        }
      }

      const auto now_tp = std::chrono::steady_clock::now();
      for (DWORD pid : live) {
        if (pid == GetCurrentProcessId()) continue;
        if (exclusions_.count(ProcessExeName(pid)) != 0) continue;
        bool known = false;
        for (const auto& s : sessions_) known = known || (s->pid == pid);
        if (known) continue;

        // Backoff: a pid whose activation failed is retried at most every
        // 30 s. Without this, a process that refuses activation (protected
        // audio paths, suspended apps) stalls this thread for up to a full
        // second on every refresh pass — a recurring loud glitch in the share.
        bool backed_off = false;
        for (auto it = activation_failures_.begin();
             it != activation_failures_.end();) {
          if (now_tp - it->second > std::chrono::seconds(30)) {
            it = activation_failures_.erase(it);
            continue;
          }
          if (it->first == pid) backed_off = true;
          ++it;
        }
        if (backed_off) continue;

        auto entry = std::make_unique<SessionCapture>();
        if (ActivateSessionClient(pid, *entry)) {
          sessions_.push_back(std::move(entry));
        } else {
          activation_failures_.emplace_back(pid, now_tp);
        }
      }
    }

    // Mix on a wall-clock schedule: all session streams share the audio
    // engine clock, so output cadence tracks elapsed time exactly. Drain and
    // mix under one sessions_mutex_ hold — the only other contenders are the
    // rare Stop()/refresh paths, so per-frame locking was pure overhead.
    const auto now = std::chrono::steady_clock::now();
    const int64_t elapsed_frames =
        std::chrono::duration_cast<std::chrono::microseconds>(now - start)
            .count() *
        sample_rate / 1000000;
    int64_t due = elapsed_frames - produced_frames;

    // Resync after large stalls (activation waits, system hiccups): bursting
    // the backlog would overflow the feeder ring and force it to drop audio
    // anyway, so skip forward instead — one clean glitch instead of seconds
    // of degraded audio.
    if (due > sample_rate / 10) {  // > 100 ms behind
      due = sample_rate / 100;     // produce just this pass's 10 ms
      produced_frames = elapsed_frames - due;
      std::lock_guard<std::mutex> lock(sessions_mutex_);
      for (auto& s : sessions_) {
        s->read_frame = s->write_frame;
        s->avail_frames = 0;
      }
    }

    mix_batch.clear();
    {
      std::lock_guard<std::mutex> lock(sessions_mutex_);
      for (auto& s : sessions_) DrainSession(*s);

      for (int64_t i = 0; i < due; ++i) {
        float mix_l = 0.0f, mix_r = 0.0f;
        for (auto& s : sessions_) {
          if (s->avail_frames == 0) continue;
          mix_l += s->ring[s->read_frame * 2];
          mix_r += s->ring[s->read_frame * 2 + 1];
          s->read_frame = (s->read_frame + 1) % s->capacity_frames;
          --s->avail_frames;
        }

        if (mix_l > 1.0f) mix_l = 1.0f;
        if (mix_l < -1.0f) mix_l = -1.0f;
        if (mix_r > 1.0f) mix_r = 1.0f;
        if (mix_r < -1.0f) mix_r = -1.0f;

        const float mono = (mix_l + mix_r) * 0.5f;
        const float amag = mono < 0.0f ? -mono : mono;
        if (amag > diag_peak) diag_peak = amag;
        mix_batch.push_back(static_cast<int16_t>(mono * 32767.0f));
      }
    }

    if (!mix_batch.empty()) {
      std::lock_guard<std::mutex> ring_lock(ring_mutex_);
      for (const int16_t v : mix_batch) PushRingFrame(v);
    }
    produced_frames += due;

    if (++diag_ticks >= 1000) {  // ~5 s at 5 ms per tick
      diag_ticks = 0;
      size_t nsess = 0;
      {
        std::lock_guard<std::mutex> lock(sessions_mutex_);
        nsess = sessions_.size();
      }
      std::cerr << "[LoopbackCapturer] multi stats: sessions=" << nsess
                << " produced=" << produced_frames
                << " peak=" << diag_peak << "\n";
      diag_peak = 0.0f;
    }

    Sleep(5);
  }

  if (task) AvRevertMmThreadCharacteristics(task);
  RoUninitialize();
  CoUninitialize();
}

// ---------------------------------------------------------------------------
// Single-client capture thread (window shares / legacy fallback)
// Reads WASAPI packets, converts to int16 mono, and writes to the ring
// buffer.  It does NOT call CaptureFrame — that is FeederThread's job.
// ---------------------------------------------------------------------------
void ApplicationLoopbackCapturer::CaptureThread() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);

  DWORD task_index = 0;
  HANDLE task = AvSetMmThreadCharacteristicsW(L"Audio", &task_index);

  const size_t in_channels = mix_format_->nChannels;
  const int bits = mix_format_->wBitsPerSample;

  bool is_float = (mix_format_->wFormatTag == WAVE_FORMAT_IEEE_FLOAT);
  if (mix_format_->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
    auto* ext = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(mix_format_);
    static const GUID kSubtypeFloat = {
        0x00000003, 0x0000, 0x0010,
        {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
    is_float = (ext->SubFormat == kSubtypeFloat);
  }

  SampleExtractor extractor = ExtractInt16;
  if (is_float && bits == 32) {
    extractor = ExtractFloat32;
  } else if (!is_float && bits == 32) {
    extractor = ExtractInt32;
  } else if (!is_float && bits == 24) {
    extractor = ExtractInt24;
  }

  const size_t bytes_per_sample = static_cast<size_t>(bits) / 8;

  while (running_) {
    DWORD wait_result = WaitForSingleObject(buffer_ready_event_, 200);
    if (!running_) break;
    if (wait_result == WAIT_TIMEOUT) continue;
    if (wait_result != WAIT_OBJECT_0) break;

    UINT32 packet_size = 0;
    while (SUCCEEDED(capture_client_->GetNextPacketSize(&packet_size)) &&
           packet_size > 0) {
      BYTE* data = nullptr;
      UINT32 num_frames = 0;
      DWORD flags = 0;

      HRESULT hr = capture_client_->GetBuffer(&data, &num_frames, &flags,
                                              nullptr, nullptr);
      if (FAILED(hr)) break;

      if (num_frames > 0) {
        const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;
        for (size_t f = 0; f < num_frames; ++f) {
          int16_t mono_sample = 0;
          if (!silent && data) {
            const BYTE* frame_ptr = data + (f * in_channels * bytes_per_sample);
            int32_t sum = 0;
            for (size_t c = 0; c < in_channels; ++c) {
              sum += extractor(frame_ptr + (c * bytes_per_sample));
            }
            mono_sample = static_cast<int16_t>(sum / static_cast<int32_t>(in_channels));
          }
          std::lock_guard<std::mutex> lock(ring_mutex_);
          PushRingFrame(mono_sample);
        }
      }
      capture_client_->ReleaseBuffer(num_frames);
    }
  }

  if (task) AvRevertMmThreadCharacteristics(task);
  CoUninitialize();
}

// ---------------------------------------------------------------------------
// FeederThread
// Fires every 10 ms via a waitable timer and calls CaptureFrame with exactly
// frames_per_10ms samples from the ring buffer.
//
// Jitter-buffer design (motivated by test_capture_wav diagnostics):
//   WASAPI loopback routinely stalls for 20-80 ms and then delivers multiple
//   batched 10 ms packets at once.  The previous 50 ms latency cap left only
//   ~0-20 ms pre-buffered, so a 72 ms WASAPI stall emptied the ring and caused
//   ~70 ms of silence to be sent to WebRTC (= audible chop).
//
//   Fix: pre-buffer 160 ms on startup before the first CaptureFrame call.
//   In steady state the ring holds ~160 ms of audio, so a 72 ms WASAPI stall
//   only drains the ring to ~88 ms -- still above the 50 ms starvation floor,
//   meaning zero silence is emitted.  A 200 ms hard cap prevents unbounded
//   latency growth after extended stalls or CPU spikes.
// ---------------------------------------------------------------------------
void ApplicationLoopbackCapturer::FeederThread() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);

  DWORD task_index = 0;
  HANDLE task = AvSetMmThreadCharacteristicsW(L"Audio", &task_index);

  const int    sample_rate     = cached_sample_rate_;
  const size_t out_channels    = 1;

  // 480 samples = one 10 ms frame at 48 kHz.
  const size_t frames_per_10ms = static_cast<size_t>(sample_rate) / 100;

  // Jitter-buffer thresholds (all in frames).
  const size_t target_prebuf  = 16 * frames_per_10ms;  // 160 ms startup fill
  const size_t max_buffered   = 20 * frames_per_10ms;  // 200 ms hard cap

  std::vector<int16_t> feed(frames_per_10ms * out_channels, int16_t{0});

  // true until the ring has at least 160 ms buffered.
  bool prebuffering = true;

  using FClock = std::chrono::steady_clock;
  auto     last_tick_time = FClock::now();
  bool     first_tick     = true;
  uint64_t tick_count     = 0;
  uint32_t w_silence      = 0;
  uint32_t w_drain        = 0;
  uint32_t w_partial      = 0;
  uint32_t w_cap_drops    = 0;
  double   w_isum         = 0.0;
  double   w_imin         = 1e9;
  double   w_imax         = 0.0;

  // Periodic auto-reset waitable timer -- fires every 10 ms.
  HANDLE timer = CreateWaitableTimerW(nullptr, /*bManualReset=*/FALSE, nullptr);
  LARGE_INTEGER due = {};
  due.QuadPart = -100000LL;  // 10 ms initial delay (100-ns units)
  SetWaitableTimer(timer, &due, /*lPeriod_ms=*/10, nullptr, nullptr, FALSE);

  timeBeginPeriod(10);

  // Drift compensation: track wall-clock vs. delivered frames so we never
  // feed audio faster than real-time (which would steadily overfill the
  // receiver's jitter buffer and cause it to flush).
  auto     feeder_start       = FClock::now();
  bool     feeder_start_valid = false;
  int64_t  total_frames_del   = 0;
  uint32_t w_drift_skips      = 0;

  while (running_) {
    if (WaitForSingleObject(timer, /*timeout_ms=*/40) == WAIT_FAILED) break;
    if (!running_) break;

    {
      auto   tnow = FClock::now();
      double intv = std::chrono::duration<double, std::milli>(
                        tnow - last_tick_time).count();
      last_tick_time = tnow;
      if (!first_tick) {
        w_isum += intv;
        if (intv < w_imin) w_imin = intv;
        if (intv > w_imax) w_imax = intv;
      }
      first_tick = false;
      ++tick_count;
    }

    std::fill(feed.begin(), feed.end(), int16_t{0});

    // Drift compensation: if we have delivered more than one 10-ms packet
    // worth of frames ahead of real-time, skip this tick entirely (do NOT
    // consume from the ring and do NOT call CaptureFrame).  This keeps the
    // RTP send rate at exactly the nominal sample rate.
    if (feeder_start_valid) {
      const auto   now_dc      = FClock::now();
      const double elapsed_sec =
          std::chrono::duration<double>(now_dc - feeder_start).count();
      const int64_t expected_frm =
          static_cast<int64_t>(elapsed_sec * sample_rate);
      if (total_frames_del >
          expected_frm + static_cast<int64_t>(frames_per_10ms)) {
        ++w_drift_skips;
        continue;
      }
    }

    bool tick_drain   = false;
    bool tick_partial = false;
    {
      std::lock_guard<std::mutex> lock(ring_mutex_);

      // Hard cap: trim oldest frames to keep latency under 200 ms.
      if (ring_frames_avail_ > max_buffered) {
        const size_t drop = ring_frames_avail_ - max_buffered;
        ring_read_frame_ = (ring_read_frame_ + drop) % ring_capacity_frames_;
        ring_frames_avail_ -= drop;
        w_cap_drops += static_cast<uint32_t>(drop);
      }

      // Startup pre-buffering: wait until the ring has 160 ms of audio.
      if (prebuffering) {
        if (ring_frames_avail_ >= target_prebuf) {
          prebuffering = false;
          feeder_start       = FClock::now();  // start drift clock NOW
          feeder_start_valid = true;
        } else {
          continue;  // still accumulating — skip CaptureFrame this tick
        }
      }

      // Consume up to 10 ms from the ring each tick.
      if (ring_frames_avail_ > 0) {
        const size_t to_copy =
            (ring_frames_avail_ < frames_per_10ms) ? ring_frames_avail_
                                                   : frames_per_10ms;
        if (to_copy < frames_per_10ms) tick_partial = true;
        for (size_t f = 0; f < to_copy; ++f) {
          const size_t rp = ring_read_frame_ * out_channels;
          std::memcpy(feed.data() + f * out_channels,
                      ring_buf_.data() + rp,
                      out_channels * sizeof(int16_t));
          ring_read_frame_ = (ring_read_frame_ + 1) % ring_capacity_frames_;
        }
        ring_frames_avail_ -= to_copy;
      } else {
        tick_drain = true;
      }
    }

    bool feed_silent = true;
    for (const int16_t s : feed) {
      if (s != 0) {
        feed_silent = false;
        break;
      }
    }
    if (feed_silent) ++w_silence;
    if (tick_drain) ++w_drain;
    if (tick_partial) ++w_partial;

    if (source_) {
      source_->CaptureFrame(feed.data(), /*bits_per_sample=*/16,
                            sample_rate, out_channels, frames_per_10ms);
      total_frames_del += static_cast<int64_t>(frames_per_10ms);
    }

    if (tick_count % 500 == 499) {  // every ~5 s
      std::cerr << "[LoopbackCapturer] feeder stats: delivered="
                << total_frames_del << " silent_ticks=" << w_silence
                << " drain=" << w_drain << " partial=" << w_partial
                << " drift_skips=" << w_drift_skips
                << " cap_drops=" << w_cap_drops
                << " source=" << (source_ ? "set" : "NULL") << "\n";
    }
  }

  CancelWaitableTimer(timer);
  CloseHandle(timer);
  timeEndPeriod(10);
  if (task) AvRevertMmThreadCharacteristics(task);
  CoUninitialize();
}

}  // namespace flutter_webrtc_plugin

#endif  // _WIN32
