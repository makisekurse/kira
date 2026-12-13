#ifndef KIRA_NATIVE_COMMON_H_
#define KIRA_NATIVE_COMMON_H_

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>

#ifdef __ANDROID__
#include <sys/resource.h>
#endif

namespace kira_native {

inline void lowerWorkerThreadPriority() {
#ifdef __ANDROID__
  thread_local bool priority_lowered = false;
  if (!priority_lowered) {
    priority_lowered = true;
    // On Linux/Android, PRIO_PROCESS with who=0 adjusts the calling thread's
    // nice value so background tile pre/post-processing never preempts Flutter.
    setpriority(PRIO_PROCESS, 0, 10);
  }
#endif
}

inline void copyError(const std::string& msg, char* buf, size_t cap) {
  if (!buf || cap == 0) return;
  const size_t n = std::min(msg.size(), cap - 1);
  std::memcpy(buf, msg.data(), n);
  buf[n] = '\0';
}

// Process-wide cancellation generation counter and UI interaction yield gate.
struct UiYieldGate {
  std::atomic<int32_t> cancel_gen{0};
  std::atomic<int32_t> ui_busy{0};
  std::mutex mu;
  std::condition_variable cv;

  int32_t bumpGeneration() {
    const int32_t next =
        cancel_gen.fetch_add(1, std::memory_order_acq_rel) + 1;
    {
      std::lock_guard<std::mutex> lock(mu);
    }
    cv.notify_all();
    return next;
  }

  int32_t currentGeneration() const {
    return cancel_gen.load(std::memory_order_acquire);
  }

  void setUiBusy(int32_t busy) {
    const int32_t normalized = busy != 0 ? 1 : 0;
    const int32_t prev =
        ui_busy.exchange(normalized, std::memory_order_acq_rel);
    if (prev != 0 && normalized == 0) {
      {
        std::lock_guard<std::mutex> lock(mu);
      }
      cv.notify_all();
    }
  }

  int32_t isUiBusy() const { return ui_busy.load(std::memory_order_acquire); }

  bool isCancelled(const int32_t* cancel_gen_ptr, int32_t expected_gen) const {
    if (cancel_gen_ptr) {
      return __atomic_load_n(cancel_gen_ptr, __ATOMIC_ACQUIRE) != expected_gen;
    }
    if (expected_gen > 0) {
      return cancel_gen.load(std::memory_order_acquire) != expected_gen;
    }
    return false;
  }

  // Returns true if the request was cancelled while yielding to UI interaction.
  bool waitWhileUiBusy(const int32_t* cancel_gen_ptr,
                       int32_t expected_gen,
                       int64_t max_yield_ms = 600) {
    if (ui_busy.load(std::memory_order_acquire) == 0) {
      return isCancelled(cancel_gen_ptr, expected_gen);
    }
    const auto deadline = std::chrono::steady_clock::now() +
                          std::chrono::milliseconds(max_yield_ms);
    std::unique_lock<std::mutex> lock(mu);
    while (ui_busy.load(std::memory_order_acquire) != 0) {
      if (isCancelled(cancel_gen_ptr, expected_gen)) {
        return true;
      }
      const auto now = std::chrono::steady_clock::now();
      if (now >= deadline) {
        break;
      }
      const auto step =
          std::min(deadline, now + std::chrono::milliseconds(25));
      cv.wait_until(lock, step);
    }
    return isCancelled(cancel_gen_ptr, expected_gen);
  }
};

}  // namespace kira_native

#endif  // KIRA_NATIVE_COMMON_H_
