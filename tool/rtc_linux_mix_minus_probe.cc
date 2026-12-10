// Isolated PulseAudio/PipeWire test. Use a disposable null sink, not the
// desktop's actual playback device. See rtc_linux_mix_minus_probe.sh.
#include "loopback_capturer.h"

#include <pulse/simple.h>

#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <string>
#include <thread>

namespace {
using namespace std::chrono_literals;
constexpr int kRate = 48000;
constexpr int kFrames = kRate / 100;
constexpr double kTau = 6.283185307179586;
constexpr int kOther = 400;
constexpr int kOwn = 1000;

bool Play(int hz) {
  const pa_sample_spec spec = {PA_SAMPLE_S16NE, kRate, 2};
  int error = 0;
  auto* client = pa_simple_new(nullptr, "SeND audio probe", PA_STREAM_PLAYBACK,
                              nullptr, "Synthetic tone", &spec, nullptr,
                              nullptr, &error);
  if (!client) return false;
  std::array<int16_t, kFrames * 2> data;
  for (int i = 0; i < kFrames; i++) {
    data[2 * i] = data[2 * i + 1] =
        static_cast<int16_t>(9000 * std::sin(kTau * hz * i / kRate));
  }
  bool ok = true;
  for (int frame = 0; frame < 360 && ok; frame++) {
    ok = pa_simple_write(client, data.data(), sizeof(data), &error) == 0;
  }
  pa_simple_free(client);
  return ok;
}

class Levels final : public libwebrtc::RTCAudioSource {
 public:
  int AddRef() const override { return ++refs_; }
  int Release() const override {
    const auto left = --refs_;
    if (!left) delete this;
    return left;
  }
  SourceType GetSourceType() const override { return kCustom; }
  void CaptureFrame(const void* data, int bits, int rate, size_t channels,
                    size_t frames) override {
    if (bits != 16 || rate != kRate || channels != 2 || frames != kFrames) return;
    if (++received < 70) return;
    const auto* pcm = static_cast<const int16_t*>(data);
    auto energy = [&](int hz) {
      double x = 0, y = 0;
      for (size_t i = 0; i < frames; i++) {
        const double phase = kTau * hz * i / kRate;
        x += pcm[i * channels] * std::sin(phase);
        y += pcm[i * channels] * std::cos(phase);
      }
      return (x * x + y * y) / (frames * frames);
    };
    other += energy(kOther);
    own += energy(kOwn);
  }
  int received = 0;
  double other = 0;
  double own = 0;
 private:
  mutable std::atomic<int> refs_{0};
};
}  // namespace

int main(int argc, char** argv) {
  if (argc > 1 && std::string(argv[1]) == "play") return Play(kOther) ? 0 : 1;
  auto mix = flutter_webrtc_plugin::CreateLoopbackCapturer("");
  libwebrtc::scoped_refptr<Levels> levels(new Levels());
  if (!mix || !mix->Start(levels)) return 2;
  bool own_played = false;
  std::thread playback([&] { own_played = Play(kOwn); });
  std::this_thread::sleep_for(2900ms);
  mix->Stop();
  playback.join();
  std::cout << "Frames=" << levels->received << " other=" << levels->other
            << " self=" << levels->own << '\n';
  return own_played && levels->received >= 150 && levels->other > 1e6 &&
                 levels->own < levels->other / 100
             ? 0 : 3;
}
