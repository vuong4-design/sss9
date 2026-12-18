# P1596 joint diagnostics handoff (local; NOT released)

Do not dispatch this as a finished Pride build. The prior matched v5 boot uses kernel a89897d and installer 87f28a6. GitHub Actions run 50376339712 attempt 2 succeeded; no XNU fetch ref/pin change is needed on that evidence.

## Pride gate: not passed

The faulting register is the nil MPSCommandBufferImageCache object, with strong evidence the Vulkan command-buffer class does not declare MTLCommandBuffer. The separate HakiosMetalCA backend advertises the protocol but its own source documents that its enqueue does not reserve submission order. Copying only its registration is not a faithful fix or a safe compatibility guarantee.

The iPhoneOS16.5 SDK declarations [MTLCommandBuffer.h](https://raw.githubusercontent.com/theos/sdks/master/iPhoneOS16.5.sdk/System/Library/Frameworks/Metal.framework/Headers/MTLCommandBuffer.h#L218-L397) have no optional section. NativeBridgeMetalFrontend.mm has reals for common encoders/commit but lacks parallelRenderCommandEncoderWithDescriptor:, both resourceStateCommandEncoder variants and both accelerationStructureCommandEncoder variants. The descriptor acceleration method is nonnull by SDK annotation; do not invent a working encoder. More fundamentally its enqueue is empty and commit submits immediately through the Rust ABI, which exposes commit and waits but no reservation. Existing timed present and logs have other fixed approximations, which should not be expanded blindly. Kernel flags, guard and Metal trace are unchanged.

Before adding conformance, establish real queue reservation/order semantics or an honest documented compatible backend route, and validate required selectors and target signatures against actual SDK. Include a positive order test: reserve A, commit B, commit A, verify A then B execution/schedule rather than just public protocol bit. Check unsupported encoder capability handling and render success without lying about support. Do not globally override conformsToProtocol, suppress SIGSEGV or substitute a dummy cache. No compile/run of an actual corrected Pride candidate happened.

## Diagnostics drafted, host validated

Local kernel branch s9/p1596-pride-mif-shadow includes MIF v2 read-only endpoint and GPU shadow. MIF V1 and active policy untouched; GPU instrumentation is bounded c68 and active lease and applies no 5s policy. The retained post-wake cooldown matters: when both original grace and cooldown are 15000 ms and completion occurs 7 ms after wake, changing only grace to 5000 ms leaves at most ~7 ms potential on that sample. The old 10 s arithmetic assumed away the anti-churn floor. Shadow does not classify a tiny job from upload bytes.

Use `node tools/test-p1596-joint-evidence.mjs` and `node tools/p1596-joint-evidence.mjs <serial.log>` offline. A historical serial with no new markers is NOT_CAPTURED. The parser verifies labels and retains absence/ambiguity. MIF endpoint is not automatically polled by the legacy collector; the analysis kit does not increase USB requests or alter reserve. No trace kit upload, installer pin update, push, CI dispatch or device test has been made for the incomplete build.
