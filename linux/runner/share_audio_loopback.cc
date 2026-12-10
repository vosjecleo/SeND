#include "loopback_capturer.h"

#ifdef HAVE_LIBPULSE
#include <pulse/pulseaudio.h>
#include <strings.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <future>
#include <map>
#include <set>
#include <thread>
#endif

namespace flutter_webrtc_plugin {
#ifdef HAVE_LIBPULSE
namespace {
using namespace std::chrono_literals;
constexpr int kRate = 48000;
constexpr size_t kChannels = 2;
constexpr size_t kFrames = kRate / 100;
constexpr size_t kSamples = kFrames * kChannels;
constexpr size_t kMaxStreams = 24;
constexpr size_t kBufferSamples = kSamples * 6;

enum class App { kUnknown, kSelf, kOther };

App PlaybackOwner(const pa_proplist* props) {
  if (!props) return App::kUnknown;
  const char* pid = pa_proplist_gets(props, PA_PROP_APPLICATION_PROCESS_ID);
  const char* binary =
      pa_proplist_gets(props, PA_PROP_APPLICATION_PROCESS_BINARY);
  const char* id = pa_proplist_gets(props, PA_PROP_APPLICATION_ID);
  if ((binary && (strcasecmp(binary, "deltiecord") == 0 ||
                  strcasecmp(binary, "send") == 0)) ||
      (id && (strcasecmp(id, "net.deltie.deltiecord") == 0 ||
              strcasecmp(id, "net.deltie.send") == 0))) return App::kSelf;
  if (!pid) return App::kUnknown;
  char* end = nullptr;
  const long value = std::strtol(pid, &end, 10);
  if (end == pid || *end != '\0' || value <= 0) return App::kUnknown;
  return value == getpid() ? App::kSelf : App::kOther;
}

class ShareAudioLoopback final : public LoopbackCapturer {
 public:
  ~ShareAudioLoopback() override { Stop(); }

  bool Start(scoped_refptr<RTCAudioSource> source) override {
    if (running_) return true;
    if (thread_.joinable()) Stop();
    monitors_.clear();
    clients_.clear();
    listing_ = false;
    listing_sinks_ = false;
    listing_clients_ = false;
    audio_ = source;
    running_ = true;
    std::promise<bool> started;
    auto ready = started.get_future();
    thread_ = std::thread(&ShareAudioLoopback::Run, this, std::move(started));
    if (ready.wait_for(2s) == std::future_status::ready && ready.get()) {
      return true;
    }
    Stop();
    return false;
  }

  void Stop() override {
    running_ = false;
    if (thread_.joinable()) thread_.join();
    audio_ = nullptr;
  }

 private:
  struct Tap {
    pa_stream* stream;
    uint32_t sink;
    std::deque<int16_t> pcm;
  };
  scoped_refptr<RTCAudioSource> audio_;
  std::atomic<bool> running_{false};
  std::thread thread_;
  pa_context* context_ = nullptr;
  std::map<uint32_t, std::string> monitors_;
  std::map<uint32_t, std::string> next_monitors_;
  std::map<uint32_t, App> clients_;
  std::map<uint32_t, App> next_clients_;
  std::map<uint32_t, Tap> taps_;
  std::set<uint32_t> seen_;
  bool listing_ = false;
  bool listing_sinks_ = false;
  bool listing_clients_ = false;

  void Remove(std::map<uint32_t, Tap>::iterator it) {
    pa_stream_disconnect(it->second.stream);
    pa_stream_unref(it->second.stream);
    taps_.erase(it);
  }

  static void Sink(pa_context*, const pa_sink_info* info, int eol, void* data) {
    auto* self = static_cast<ShareAudioLoopback*>(data);
    if (eol != 0) {
      self->monitors_.swap(self->next_monitors_);
      self->listing_sinks_ = false;
      return;
    }
    if (info && info->monitor_source_name) {
      self->next_monitors_[info->index] = info->monitor_source_name;
    }
  }

  static void Client(pa_context*, const pa_client_info* info, int eol,
                     void* data) {
    auto* self = static_cast<ShareAudioLoopback*>(data);
    if (eol != 0) {
      self->clients_.swap(self->next_clients_);
      self->listing_clients_ = false;
      return;
    }
    if (info) self->next_clients_[info->index] = PlaybackOwner(info->proplist);
  }

  static void Input(pa_context* context, const pa_sink_input_info* info,
                    int eol, void* data) {
    auto* self = static_cast<ShareAudioLoopback*>(data);
    if (eol != 0) {
      for (auto it = self->taps_.begin(); it != self->taps_.end();) {
        auto current = it++;
        if (eol < 0 || !self->seen_.count(current->first)) self->Remove(current);
      }
      self->listing_ = false;
      return;
    }
    if (!info || info->mute) return;
    const auto monitor = self->monitors_.find(info->sink);
    if (monitor == self->monitors_.end()) return;
    const auto owner = PlaybackOwner(info->proplist);
    const auto client = self->clients_.find(info->client);
    const auto client_owner = client == self->clients_.end() ? App::kUnknown
                                                            : client->second;
    if (owner == App::kSelf || client_owner == App::kSelf ||
        (owner != App::kOther && client_owner != App::kOther)) return;
    const uint32_t id = info->index;
    self->seen_.insert(id);
    auto active = self->taps_.find(id);
    if (active != self->taps_.end()) {
      if (active->second.sink == info->sink) return;
      self->Remove(active);
    }
    if (self->taps_.size() >= kMaxStreams) return;
    const pa_sample_spec spec = {PA_SAMPLE_S16NE, kRate, kChannels};
    auto* tap = pa_stream_new(context, "SeND share: application audio", &spec, nullptr);
    if (!tap) return;
    const uint32_t fragment = kSamples * sizeof(int16_t);
    const pa_buffer_attr attributes = {fragment * 8, UINT32_MAX, UINT32_MAX,
                                      UINT32_MAX, fragment};
    // Never fall back to the full sink monitor. The server must attach this
    // recorder to the specific playback stream, or it contributes no audio.
    if (pa_stream_set_monitor_stream(tap, id) < 0 ||
        pa_stream_connect_record(tap, monitor->second.c_str(), &attributes,
          static_cast<pa_stream_flags_t>(PA_STREAM_DONT_MOVE |
                                         PA_STREAM_ADJUST_LATENCY)) < 0) {
      pa_stream_unref(tap);
      return;
    }
    self->taps_.emplace(id, Tap{tap, info->sink, {}});
  }

  void Poll() {
    if (!listing_sinks_) {
      next_monitors_.clear();
      if (auto* op = pa_context_get_sink_info_list(context_, Sink, this)) {
        listing_sinks_ = true;
        pa_operation_unref(op);
      }
    }
    if (!listing_clients_) {
      next_clients_.clear();
      if (auto* op = pa_context_get_client_info_list(context_, Client, this)) {
        listing_clients_ = true;
        pa_operation_unref(op);
      }
    }
    if (!monitors_.empty() && !listing_) {
      seen_.clear();
      if (auto* op = pa_context_get_sink_input_info_list(context_, Input, this)) {
        listing_ = true;
        pa_operation_unref(op);
      }
    }
  }

  void SendFrame() {
    std::array<int32_t, kSamples> sums{};
    for (auto it = taps_.begin(); it != taps_.end();) {
      auto current = it++;
      auto& tap = current->second;
      const auto state = pa_stream_get_state(tap.stream);
      if (state == PA_STREAM_FAILED || state == PA_STREAM_TERMINATED) {
        Remove(current);
        continue;
      }
      if (state != PA_STREAM_READY) continue;
      // Only process a bounded number of fragments per tick.
      for (int fragment = 0; fragment < 8; fragment++) {
        const void* input = nullptr;
        size_t bytes = 0;
        if (pa_stream_peek(tap.stream, &input, &bytes) < 0 || bytes == 0) break;
        const size_t count = bytes / sizeof(int16_t);
        const auto* samples = static_cast<const uint8_t*>(input);
        const size_t start = count > kBufferSamples ? count - kBufferSamples : 0;
        for (size_t sample = start; sample < count; sample++) {
          int16_t value = 0;
          if (samples) std::memcpy(&value, samples + sample * sizeof(value), sizeof(value));
          tap.pcm.push_back(value);
        }
        pa_stream_drop(tap.stream);
        while (tap.pcm.size() > kBufferSamples) tap.pcm.pop_front();
      }
      for (size_t i = 0; i < kSamples && !tap.pcm.empty(); i++) {
        sums[i] += tap.pcm.front();
        tap.pcm.pop_front();
      }
    }
    std::array<int16_t, kSamples> pcm{};
    for (size_t i = 0; i < pcm.size(); i++) {
      pcm[i] = static_cast<int16_t>(std::clamp(sums[i], -32768, 32767));
    }
    if (running_ && audio_) {
      audio_->CaptureFrame(pcm.data(), 16, kRate, kChannels, kFrames);
    }
  }

  void Run(std::promise<bool> started) {
    pa_mainloop* loop = pa_mainloop_new();
    context_ = loop ? pa_context_new(pa_mainloop_get_api(loop), "SeND share audio") : nullptr;
    bool ready = false;
    if (context_ && pa_context_connect(context_, nullptr, PA_CONTEXT_NOFLAGS, nullptr) >= 0) {
      auto deadline = std::chrono::steady_clock::now() + 1500ms;
      while (running_ && std::chrono::steady_clock::now() < deadline) {
        if (pa_mainloop_iterate(loop, 0, nullptr) < 0) break;
        const auto state = pa_context_get_state(context_);
        if (!PA_CONTEXT_IS_GOOD(state)) break;
        if (state == PA_CONTEXT_READY) {
          if (!listing_sinks_ && monitors_.empty()) Poll();
          if (!monitors_.empty()) {
            ready = true;
            break;
          }
        }
        std::this_thread::sleep_for(4ms);
      }
    }
    started.set_value(ready);
    auto frame = std::chrono::steady_clock::now();
    auto poll = frame;
    while (ready && running_) {
      if (pa_mainloop_iterate(loop, 0, nullptr) < 0 ||
          pa_context_get_state(context_) != PA_CONTEXT_READY) break;
      const auto now = std::chrono::steady_clock::now();
      if (now >= poll) {
        Poll();
        poll = now + 250ms;
      }
      if (now >= frame) {
        SendFrame();
        frame += 10ms;
        if (now - frame > 20ms) frame = now + 10ms;
      }
      std::this_thread::sleep_for(2ms);
    }
    while (!taps_.empty()) Remove(taps_.begin());
    if (context_) {
      pa_context_disconnect(context_);
      pa_context_unref(context_);
      context_ = nullptr;
    }
    if (loop) pa_mainloop_free(loop);
    running_ = false;
  }
};
}  // namespace
#endif

std::unique_ptr<LoopbackCapturer> CreateLoopbackCapturer(const std::string&) {
#ifdef HAVE_LIBPULSE
  return std::make_unique<ShareAudioLoopback>();
#else
  return nullptr;
#endif
}
}  // namespace flutter_webrtc_plugin
