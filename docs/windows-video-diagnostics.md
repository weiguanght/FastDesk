# Windows GPU failure handling and video diagnostics

This follow-up is based on the current pinned hwcodec 0.7.1 source, not a full
upstream dependency upgrade. It fixes confirmed failure-path issues and adds
opt-in measurements; it does not claim an end-to-end FPS/latency improvement.

## GPU Query fixes

- Failed `GetData` HRESULTs return false immediately instead of requesting up
  to 901 sleeps after the device/query has already failed.
- Pending polling keeps the existing short spin and Sleep(1), but also checks
  a one-second monotonic elapsed budget. This cannot interrupt a driver call
  blocked inside `GetData` itself.
- EVENT queries use End only. The existing `BeginQuery` API is retained as a
  no-op because the legacy NV/MFX callers share the same EVENT query type.
- Both FFmpeg and native MFX shader conversion paths propagate Query failure;
  they do not publish a texture after a failed synchronization. Existing
  decoder/software fallback and codec negotiation are unchanged.

The dependency patch is made against the app's existing `81d6ff4` revision.
Its default master does not yet contain that revision's Apple/Android work, so
the small Windows PR targets the existing pinned-source branch rather than
silently merging additional platform changes into the library's master.
The application pins the resulting Windows-fix commit exactly. Library version,
dependency graph, codecs and non-Windows runtime code are unchanged.

## Enable diagnostics only for an isolated test process

Before starting the isolated sender and receiver in PowerShell:

```powershell
$env:FASTDESK_VIDEO_TRACE = "1"
```

The flag is read once per process. Already-running services do not inherit it;
do not stop production connections merely to enable diagnostic logs. Start a
separate test instance using the existing isolation procedure. Remove the flag
before normal launches:

```powershell
Remove-Item Env:FASTDESK_VIDEO_TRACE
```

With the flag absent, Rust timers do not sample the clock, allocate histograms,
read the decoder queue or acquire diagnostic locks. The native Query deadline
remains active for correctness, but its optional telemetry does not acquire
locks or write logs when disabled.

## Logged stages and interpretation

`video_trace_windows` reports, at most once per two seconds per active stage
per process:

| Stage | Measurement |
| --- | --- |
| `capture` | Capturer frame call, including wait/readback/dedup; also includes unsuccessful capture attempts |
| `convert` | Frame-to-encoder-input preparation; texture input is not a CPU YUV conversion |
| `encode` | Application encoder wrapper through compressed VideoFrame creation |
| `enqueue` | Submission into the existing subscriber/send queues, not peer delivery |
| `server_queue_wait` | Existing local video-queue timestamp to dequeue before socket send |
| `socket_send` | Existing async socket-send call, including scheduling/socket backpressure, not RTT |
| `decode_convert` | Decoder wrapper, conversion and GPU synchronization; includes decoder failure handling |
| `ui_handoff` | Synchronous renderer/Flutter notification handoff, not DWM/optical presentation |

Fields include sample count, mean/max microseconds, histogram P95/P99 upper
bounds and window duration. `queue_max` is the maximum remaining compressed
receiver-queue depth observed after decoding, not queue age or a drop counter.
Eight fixed histograms are aggregated per process, not per session/display;
use one isolated video session when comparing stages.

Histogram resolution is 1 ms below 256 ms and 8 ms thereafter. Values above
2304 ms use an overflow bucket whose reported upper bound is the observed
maximum. These are labelled `p95_upper_us`/`p99_upper_us`, not exact percentiles.
Idle stages emit on their next sample; sample counts/window durations are not
remote displayed FPS. Do not sum stage P95s to claim end-to-end latency.

`video_trace_gpu_query` separately reports Query sample count, mean/max wait
and failure count at most once per two seconds. It does not provide Query
P95/P99 or actual GPU scheduling timestamps. A failed HRESULT can additionally
appear at trace log level; there are no new unthrottled high-level per-frame
diagnostic logs.

Both clocks are monotonic (`Instant`/`steady_clock`, using QPC on the Windows
implementations), not wall-clock cross-device timestamps. Diagnostic collection
has overhead when enabled; compare on/off and disable it for final throughput
acceptance. This does not replace visible-frame or optical two-device tests.

## Validation and regression surface

- The existing Query source-probe design is compiled from the pinned production
  Query/BeginQuery functions with a fake GetData/Sleep provider. It checks normal
  pending readiness, immediate HRESULT failure and End-only EVENT usage. This
  is not a real driver-removal or hardware-GPU performance test.
- Three production histogram tests cover percentile/queue reporting, long-tail
  overflow, and empty/reset windows. Local diagnostics enable/disable checks
  also compile the production module and exercise lazy queue sampling.
- The Windows-only installer job compiles the actual native/Rust implementation,
  reruns these checks and the existing two D3D11 WARP readback tests. Other
  platform installers and release publication are not requested.

Existing paths changed necessarily:

- hwcodec Windows `win.cpp`: shared EVENT query use, failed/pending polling and
  optional Query telemetry. Normal ready-query synchronization remains.
- hwcodec FFmpeg/MFX decoder shader branches: honor the existing Query result
  before using output; NV and processor branches already checked it.
- `src/platform/mod.rs`: Windows-only registration of the new diagnostic module.
- `src/server/video_service.rs`: Windows-only timers around existing capture,
  preparation, encode and enqueue calls; old call order/return paths remain.
- `src/server/connection.rs`: Windows-only local queue/send timing; no lock is
  held across await and no new acknowledgement/backpressure rule is introduced.
- `src/client.rs`: Windows-only decode/renderer timing and lazy queue-depth read;
  existing frame, failure and FPS feedback handling remains.
- `libs/scrap/Cargo.toml` and `Cargo.lock`: exact dependency revision only, needed
  to include the Windows native fixes; inspect the exact old/new commit range.
- Installer workflow: run the narrow Windows regressions and reject failed app
  builds before packaging. Default platform remains Windows; publish remains off.

No video protocol, packet/queue structure, FPS/quality policy, shader algorithm,
texture ownership, audio, macOS, Android or iOS runtime path is rewritten. The
unused frame-rate setter and window resize/black-screen fixes remain separate
issues; there is no evidence they caused the observed test's long tail.
