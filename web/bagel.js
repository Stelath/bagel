// Thin call bridge between the game's wasm and WebGPU. WebGPU objects live in a
// handle table; the Zig backend (src/gpu/webgpu) makes every rendering decision.
// With `?smoke` in the URL the page runs the engine self-test and records the outcome
// in document.body.dataset: `bagel` is "ok" or "error: <message>", `log` holds the log lines.

const canvas = document.getElementById("bagel");
const smoke = new URLSearchParams(location.search).has("smoke");
const handles = new Map();
let nextHandle = 1;
const add = (object) => (handles.set(nextHandle, object), nextHandle++);
const get = (handle) => handles.get(handle);
// An automatic layout leaves out what the shader does not use, and refuses a group that has it.
const bindGroup = (device, pipeline, entries) =>
  device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: entries.filter((e) => pipeline.bound.has(e.binding)) });

let memory;
// The last pipeline set, in the one pass open: the one a bind group set next is for.
let pipelineSet;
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
  // The Zig backend checks for each feature: it times frames, and uploads BC textures, only if it is there.
  const requiredFeatures = ["timestamp-query", "texture-compression-bc"].filter((f) => adapter.features.has(f));
  const device = await adapter.requestDevice({ requiredFeatures });
  let gpuError = null;
  device.addEventListener("uncapturederror", (event) => {
    gpuError ??= event.error.message;
    fail(event.error.message);
  });
  let context;
  const timestampWrites = (querySet, begin, end) =>
    querySet ? { querySet: get(querySet), beginningOfPassWriteIndex: begin < 0 ? undefined : begin, endOfPassWriteIndex: end } : undefined;

  const webgpu = {
    device: () => add(device),
    destroyDevice: (device) => get(device).destroy(),
    hasFeature: (device, name, nameLen) => get(device).features.has(str(name, nameLen)),
    createQuerySet: (device, count) => add(get(device).createQuerySet({ type: "timestamp", count })),
    canvasWidth: () => canvas.width,
    canvasHeight: () => canvas.height,
    configureCanvas(device, format, formatLen, usage) {
      context = canvas.getContext("webgpu");
      context.configure({ device: get(device), format: str(format, formatLen), usage, alphaMode: "opaque" });
      return add(context);
    },
    createBuffer: (device, size, usage) => add(get(device).createBuffer({ size, usage })),
    writeBuffer: (device, buffer, offset, data, len) => get(device).queue.writeBuffer(get(buffer), offset, memory.buffer, data, len),
    createTexture: (device, width, height, layers, volume, mipLevelCount, format, formatLen, usage) =>
      add(get(device).createTexture({ size: [width, height, layers], dimension: volume ? "3d" : "2d", mipLevelCount, format: str(format, formatLen), usage })),
    createView: (texture, dimension, dimensionLen) => add(get(texture).createView({ dimension: str(dimension, dimensionLen) })),
    writeTexture(device, texture, level, layer, data, len) {
      const t = get(texture);
      const width = Math.max(1, t.width >> level);
      const height = Math.max(1, t.height >> level);
      // A BC level is copied in whole 4x4 blocks, a row of blocks at a time.
      const block = t.format.startsWith("bc") ? 4 : 1;
      const rows = Math.ceil(height / block);
      const size = [Math.ceil(width / block) * block, rows * block];
      get(device).queue.writeTexture({ texture: t, mipLevel: level, origin: [0, 0, layer] }, new Uint8Array(memory.buffer, data, len), { bytesPerRow: len / rows }, size);
    },
    destroyTexture: (texture, view) => (get(texture).destroy(), handles.delete(texture), handles.delete(view)),
    createSampler: (device, desc, descLen) => add(get(device).createSampler(JSON.parse(str(desc, descLen)))),
    createShaderModule(device, code, codeLen) {
      const text = str(code, codeLen);
      const module = get(device).createShaderModule({ code: text });
      module.bound = new Set([...text.matchAll(/@binding\((\d+)\)/g)].map((m) => Number(m[1])));
      return add(module);
    },
    createRenderPipeline(device, module, desc, descLen) {
      const d = JSON.parse(str(desc, descLen));
      d.vertex.module = d.fragment.module = get(module);
      return add(Object.assign(get(device).createRenderPipeline(d), { bound: get(module).bound }));
    },
    createComputePipeline: (device, module, entry, entryLen) =>
      add(Object.assign(get(device).createComputePipeline({ layout: "auto", compute: { module: get(module), entryPoint: str(entry, entryLen) } }), { bound: get(module).bound })),
    createBindGroup(device, pipeline, resources, count) {
      const entries = [...new Uint32Array(memory.buffer, resources, count)].map(get).map((r, i) => ({ binding: i, resource: r instanceof GPUBuffer ? { buffer: r } : r }));
      const made = get(pipeline);
      // An automatic layout fits only the pipeline that made it: for another with the same bindings (a shader's
      // variant), setBindGroup makes the group again from the same entries, once.
      return add({ device: get(device), entries, groups: new Map([[made, bindGroup(get(device), made, entries)]]) });
    },
    currentTexture(context, width, height) {
      // Assigning a canvas dimension replaces its image even when the value is the same.
      if (canvas.width !== width) canvas.width = width;
      if (canvas.height !== height) canvas.height = height;
      return add(get(context).getCurrentTexture());
    },
    createCommandEncoder: (device) => add(get(device).createCommandEncoder()),
    beginComputePass: (encoder, querySet, begin, end) =>
      add(get(encoder).beginComputePass({ timestampWrites: timestampWrites(querySet, begin, end) })),
    beginRenderPass: (encoder, texture, level, layer, load, r, g, b, a, depth, depthLayer, depthLoad, clearDepth, querySet, begin, end) =>
      add(get(encoder).beginRenderPass({
        colorAttachments: texture ? [{
          view: get(texture).createView({ dimension: "2d", baseMipLevel: level, mipLevelCount: 1, baseArrayLayer: layer, arrayLayerCount: 1 }),
          clearValue: { r, g, b, a },
          loadOp: load ? "load" : "clear",
          storeOp: "store",
        }] : [],
        depthStencilAttachment: depth
          ? {
            view: get(depth).createView({ dimension: "2d", baseArrayLayer: depthLayer, arrayLayerCount: 1 }),
            depthClearValue: clearDepth,
            depthLoadOp: depthLoad ? "load" : "clear",
            depthStoreOp: "store",
          }
          : undefined,
        timestampWrites: timestampWrites(querySet, begin, end),
      })),
    setPipeline: (pass, pipeline) => get(pass).setPipeline(pipelineSet = get(pipeline)),
    setBindGroup(pass, index, group) {
      const g = get(group);
      let made = g.groups.get(pipelineSet);
      if (!made) g.groups.set(pipelineSet, made = bindGroup(g.device, pipelineSet, g.entries));
      get(pass).setBindGroup(index, made);
    },
    dispatchWorkgroups: (pass, x) => get(pass).dispatchWorkgroups(x),
    dispatchWorkgroupsIndirect: (pass, buffer, offset) => get(pass).dispatchWorkgroupsIndirect(get(buffer), offset),
    setVertexBuffer: (pass, slot, buffer) => get(pass).setVertexBuffer(slot, get(buffer)),
    setIndexBuffer: (pass, buffer, format, formatLen) => get(pass).setIndexBuffer(get(buffer), str(format, formatLen)),
    draw: (pass, vertexCount, instanceCount) => get(pass).draw(vertexCount, instanceCount),
    drawIndexedIndirect: (pass, buffer, offset) => get(pass).drawIndexedIndirect(get(buffer), offset),
    end: (pass) => get(pass).end(),
    copyBufferToBuffer: (encoder, src, srcOffset, dst, size) => get(encoder).copyBufferToBuffer(get(src), srcOffset, get(dst), 0, size),
    resolveQuerySet: (encoder, querySet, count, dst) => get(encoder).resolveQuerySet(get(querySet), 0, count, get(dst), 0),
    copyTextureToBuffer: (encoder, texture, buffer, bytesPerRow, width, height) =>
      get(encoder).copyTextureToBuffer({ texture: get(texture) }, { buffer: get(buffer), bytesPerRow }, [width, height]),
    submit: (device, encoder) => get(device).queue.submit([get(encoder).finish()]),
    // A destroyed buffer rejects its mapping; Zig stops polling it.
    mapRead: (buffer) => get(buffer).mapAsync(GPUMapMode.READ).catch(() => {}),
    readMapped(buffer, dst, len) {
      const b = get(buffer);
      if (b.mapState !== "mapped") return false;
      new Uint8Array(memory.buffer, dst, len).set(new Uint8Array(b.getMappedRange(0, len)));
      b.unmap();
      return true;
    },
    destroyBuffer: (buffer) => (get(buffer).destroy(), handles.delete(buffer)),
    release: (handle) => handles.delete(handle),
  };

  const log = [];
  const bagel = {
    print(level, text, len) {
      const line = str(text, len);
      log.push(line);
      document.body.dataset.log = log.join("\n");
      console[["error", "warn", "info", "debug"][level]](line);
    },
  };

  const { instance } = await WebAssembly.instantiateStreaming(fetch("game.wasm"), { webgpu, bagel });
  memory = instance.exports.memory;
  const { bagel_init, bagel_frame, bagel_smoke, bagel_resize } = instance.exports;

  // In the self-test every WebGPU error lands in these scopes, popped once it finishes.
  const scopes = ["validation", "out-of-memory", "internal"];
  if (smoke) for (const scope of scopes) device.pushErrorScope(scope);
  if (!bagel_init(smoke)) return fail("bagel_init failed");
  if (!smoke) listenForInput(instance.exports);

  let last = performance.now();
  async function finish(passed) {
    const errors = [];
    for (const _ of scopes) errors.push(await device.popErrorScope());
    const message = errors.find((e) => e)?.message ?? gpuError ?? (passed ? null : "self-test failed");
    if (message) fail(message);
    else document.body.dataset.bagel = "ok";
  }
  function frame(now) {
    try {
      if (smoke) {
        const result = bagel_smoke();
        if (result) return finish(result === 1);
      } else {
        // The surface follows the canvas's displayed size in device pixels, as the desktop drawable follows the window.
        const width = Math.max(1, Math.round(canvas.clientWidth * devicePixelRatio));
        const height = Math.max(1, Math.round(canvas.clientHeight * devicePixelRatio));
        if (width !== canvas.width || height !== canvas.height) bagel_resize(width, height);
        if (!bagel_frame((now - last) / 1000)) return fail("bagel_frame failed");
      }
    } catch (error) {
      return fail(error.message);
    }
    last = now;
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}

// KeyboardEvent.code to USB HID usage ID, the key numbering the engine uses.
const keyCodes = {
  Enter: 40, Escape: 41, Backspace: 42, Tab: 43, Space: 44, ArrowRight: 79, ArrowLeft: 80, ArrowDown: 81, ArrowUp: 82,
  ControlLeft: 224, ShiftLeft: 225, AltLeft: 226, MetaLeft: 227, ControlRight: 228, ShiftRight: 229, AltRight: 230, MetaRight: 231,
};
for (let i = 0; i < 26; i++) keyCodes[`Key${String.fromCharCode(65 + i)}`] = 4 + i;
for (let i = 1; i <= 10; i++) keyCodes[`Digit${i % 10}`] = 29 + i;

function listenForInput({ bagel_key, bagel_mouse_button, bagel_mouse_move, bagel_wheel, bagel_blur }) {
  const key = (down) => (event) => {
    const code = keyCodes[event.code];
    if (code === undefined) return;
    bagel_key(code, down);
    event.preventDefault();
  };
  addEventListener("keydown", key(true));
  addEventListener("keyup", key(false));
  addEventListener("blur", bagel_blur);
  canvas.addEventListener("mousedown", (event) => bagel_mouse_button(event.button, true));
  addEventListener("mouseup", (event) => bagel_mouse_button(event.button, false));
  addEventListener("mousemove", (event) => bagel_mouse_move(event.movementX, event.movementY));
  canvas.addEventListener("contextmenu", (event) => event.preventDefault()); // the right button looks around
  // shortcut: a pixel-mode wheel notch taken as 100 pixels, a line-mode one as 3 lines; measure per browser if wheel input matters.
  canvas.addEventListener("wheel", (event) => {
    bagel_wheel(-event.deltaY / (event.deltaMode === 0 ? 100 : 3));
    event.preventDefault();
  }, { passive: false });
}

main().catch((error) => fail(error.message));
