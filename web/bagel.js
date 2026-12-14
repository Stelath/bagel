// Thin call bridge between the game's wasm and WebGPU. WebGPU objects live in a
// handle table; the Zig backend (src/gpu/webgpu) makes every rendering decision.

const canvas = document.getElementById("bagel");
const handles = new Map();
let nextHandle = 1;
const add = (object) => (handles.set(nextHandle, object), nextHandle++);
const get = (handle) => handles.get(handle);

let memory;
const decoder = new TextDecoder();
const str = (ptr, len) => decoder.decode(new Uint8Array(memory.buffer, ptr, len));

function fail(message) {
  document.body.dataset.bagel = `error: ${message}`;
  document.body.textContent = message;
}

async function main() {
  if (!navigator.gpu) return fail("WebGPU is not available in this browser.");
  const adapter = await navigator.gpu.requestAdapter();
  if (!adapter) return fail("WebGPU is not available: no adapter.");
  const device = await adapter.requestDevice();
  let gpuError = null;
  device.addEventListener("uncapturederror", (event) => (gpuError ??= event.error.message));

  const webgpu = {
    device: () => add(device),
    configureCanvas(device, format, formatLen) {
      const context = canvas.getContext("webgpu");
      context.configure({ device: get(device), format: str(format, formatLen), alphaMode: "opaque" });
      return add(context);
    },
    createShaderModule: (device, code, codeLen) => add(get(device).createShaderModule({ code: str(code, codeLen) })),
    createRenderPipeline: (device, module, vs, vsLen, fs, fsLen, format, formatLen) =>
      add(get(device).createRenderPipeline({
        layout: "auto",
        vertex: { module: get(module), entryPoint: str(vs, vsLen) },
        fragment: { module: get(module), entryPoint: str(fs, fsLen), targets: [{ format: str(format, formatLen) }] },
      })),
    currentTextureView: (context) => add(get(context).getCurrentTexture().createView()),
    createCommandEncoder: (device) => add(get(device).createCommandEncoder()),
    beginRenderPass: (encoder, view, r, g, b, a) =>
      add(get(encoder).beginRenderPass({
        colorAttachments: [{ view: get(view), clearValue: { r, g, b, a }, loadOp: "clear", storeOp: "store" }],
      })),
    setPipeline: (pass, pipeline) => get(pass).setPipeline(get(pipeline)),
    draw: (pass, vertexCount, instanceCount, firstVertex, firstInstance) =>
      get(pass).draw(vertexCount, instanceCount, firstVertex, firstInstance),
    end: (pass) => get(pass).end(),
    finish: (encoder) => add(get(encoder).finish()),
    submit: (device, commands) => get(device).queue.submit([get(commands)]),
    release: (handle) => handles.delete(handle),
  };

  const { instance } = await WebAssembly.instantiateStreaming(fetch("game.wasm"), { webgpu });
  memory = instance.exports.memory;
  const { bagel_init, bagel_frame } = instance.exports;

  device.pushErrorScope("validation");
  if (!bagel_init()) return fail("bagel_init failed");

  let last = performance.now();
  let first = true;
  function frame(now) {
    let ok;
    try {
      ok = bagel_frame((now - last) / 1000);
    } catch (error) {
      return fail(error.message);
    }
    last = now;
    if (!ok) return fail("bagel_frame failed");
    if (first) {
      first = false;
      smokeCheck(device, () => gpuError);
    }
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}

// Test hook: records whether the first frame rendered cleanly and its centre pixel.
function smokeCheck(device, uncaptured) {
  // Read the canvas in the same task as the frame, before the browser presents it.
  const probe = document.createElement("canvas");
  probe.width = probe.height = 1;
  const ctx = probe.getContext("2d", { willReadFrequently: true });
  ctx.drawImage(canvas, canvas.width / 2, canvas.height / 2, 1, 1, 0, 0, 1, 1);
  document.body.dataset.pixel = ctx.getImageData(0, 0, 1, 1).data.join(",");
  device.popErrorScope().then(async (error) => {
    await device.queue.onSubmittedWorkDone();
    const message = error?.message ?? uncaptured();
    document.body.dataset.bagel = message ? `error: ${message}` : "ok";
  });
}

main().catch((error) => fail(error.message));
