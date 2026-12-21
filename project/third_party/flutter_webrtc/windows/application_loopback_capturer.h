#ifndef APPLICATION_LOOPBACK_CAPTURER_H_
#define APPLICATION_LOOPBACK_CAPTURER_H_

#ifdef _WIN32

#include <atomic>
#include <chrono>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include <audioclient.h>
#include <windows.h>

#include "loopback_capturer.h"

namespace flutter_webrtc_plugin {

// Windows WASAPI implementation of LoopbackCapturer supporting Windows 10
// (2004+, build 19041) and Windows 11 via native process loopback capture.
//
// Window share (target_pid_ != 0):
//   Uses AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK with INCLUDE mode to
//   capture only the target application and its child processes.
//
// Screen share (target_pid_ == 0):
//   Additive multi-process capture. The EXCLUDE mode of the underlying API
//   subtracts only ONE process tree, which cannot remove mixer processes
//   (Voicemeeter/Voicemod) that re-render the call audio as their own
//   streams. Instead every active, non-excluded audio session is captured
//   with its own INCLUDE-process-tree client and all streams are summed in
//   software — digital mixing is exact, unlike subtraction. Excluded:
//   DawnChat itself, the Voicemeeter/Voicemod family, plus any exe names
//   listed in share-audio-exclusions.txt next to the executable.
//
// Fallback:
//   On pre-2004 Windows builds (< 19041) where process loopback activation
//   is unavailable, falls back to standard master endpoint loopback.
class ApplicationLoopbackCapturer : public LoopbackCapturer {
 public:
  ApplicationLoopbackCapturer();
  ~ApplicationLoopbackCapturer() override;

  // Call before Start() to isolate audio from a specific process.
  // Pass 0 (default) to capture all system audio.
  void SetTargetProcessId(DWORD pid) { target_pid_ = pid; }

  bool Start(scoped_refptr<RTCAudioSource> source) override;
  void Stop() override;

 private:
  // One INCLUDE-process-tree capture client for a single audio session.
  struct SessionCapture {
    IAudioClient* client = nullptr;
    IAudioCaptureClient* capture = nullptr;
    DWORD pid = 0;
    // Per-session ring of float stereo frames awaiting mixdown.
    std::vector<float> ring;
    size_t capacity_frames = 0;
    size_t write_frame = 0;
    size_t read_frame = 0;
    size_t avail_frames = 0;
  };

  // Single-process / window share init.
  IAudioClient* TryInitApplicationLoopback();
  // Legacy endpoint loopback fallback (pre-19041 Windows).
  IAudioClient* TryInitLegacyEndpointLoopback();

  // Multi-process (screen share) capture.
  bool StartMultiCapture();
  void StopMultiCapture();
  void CaptureThreadMulti();
  // Activates one INCLUDE-process-tree client for pid. Must be called on a
  // COM-MTA thread.
  bool ActivateSessionClient(DWORD pid, SessionCapture& out);
  // PIDs with active audio sessions on the default render endpoint.
  std::vector<DWORD> EnumerateAudioSessionPids();

  static std::wstring ProcessExeName(DWORD pid);
  static std::set<std::wstring> LoadExclusionList();

  // Drain available WASAPI packets of one session into its float ring.
  void DrainSession(SessionCapture& s);
  // Push one mono int16 frame into the shared (feeder) ring buffer.
  // Caller must hold ring_mutex_.
  void PushRingFrame(int16_t v);

  void CaptureThread();
  void FeederThread();

  scoped_refptr<RTCAudioSource> source_;
  std::atomic<bool> running_{false};
  std::thread capture_thread_;
  std::thread feeder_thread_;

  IAudioClient* audio_client_ = nullptr;
  IAudioCaptureClient* capture_client_ = nullptr;
  WAVEFORMATEX* mix_format_ = nullptr;

  // Event signalled by WASAPI when a buffer period has elapsed.
  HANDLE buffer_ready_event_ = nullptr;

  // Ring buffer used to decouple the WASAPI capture thread from the
  // WebRTC feeder thread.  CaptureThread writes here; FeederThread reads.
  std::mutex ring_mutex_;
  std::vector<int16_t> ring_buf_;   // capacity: ring_capacity_frames_ * cached_out_channels_
  size_t ring_capacity_frames_ = 0;
  size_t ring_write_frame_     = 0;
  size_t ring_read_frame_      = 0;
  size_t ring_frames_avail_    = 0;

  // Audio format cached from mix_format_ for use by FeederThread.
  int    cached_sample_rate_   = 48000;
  size_t cached_out_channels_  = 1;

  // 0 = capture all system audio (multi-process additive capture).
  // Non-zero = capture only that process (INCLUDE mode).
  DWORD  target_pid_           = 0;

  // Multi-process capture state (screen shares only).
  bool multi_mode_ = false;
  std::vector<std::unique_ptr<SessionCapture>> sessions_;
  std::mutex sessions_mutex_;
  // Format conversion facts cached for the multi capture thread.
  bool   multi_is_float_    = false;
  int    multi_bits_        = 0;
  size_t multi_in_channels_ = 0;
  // Exclusion snapshot taken at capture start (reloaded per share so file
  // edits apply on the next share without restarting the app).
  std::set<std::wstring> exclusions_;
  // PIDs whose activation recently failed, with the failure time — retried
  // after a backoff instead of stalling the capture thread every refresh.
  std::vector<std::pair<DWORD, std::chrono::steady_clock::time_point>>
      activation_failures_;

  typedef int16_t (*SampleExtractor)(const BYTE*);

  static int16_t ExtractFloat32(const BYTE* ptr) {
    float v = *reinterpret_cast<const float*>(ptr);
    if (v >  1.0f) v =  1.0f;
    if (v < -1.0f) v = -1.0f;
    return static_cast<int16_t>(v * 32767.0f);
  }

  static int16_t ExtractInt32(const BYTE* ptr) {
    // Shift right 16 bits to get down to 16-bit range
    return static_cast<int16_t>((*reinterpret_cast<const INT32*>(ptr)) >> 16);
  }

  static int16_t ExtractInt24(const BYTE* ptr) {
    // Read 3 little-endian bytes
    INT32 s = static_cast<INT32>(ptr[0] | (ptr[1] << 8) | (ptr[2] << 16));
    if (s & 0x00800000) s |= static_cast<INT32>(0xFF000000); // sign-extend
    return static_cast<int16_t>(s >> 8);
  }

  static int16_t ExtractInt16(const BYTE* ptr) {
    return *reinterpret_cast<const int16_t*>(ptr);
  }
};

}  // namespace flutter_webrtc_plugin

#endif  // _WIN32
#endif  // APPLICATION_LOOPBACK_CAPTURER_H_
