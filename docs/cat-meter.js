"use strict";

// This small CPU renderer handles the bundled Sculta mesh only. It draws once
// per change, so a background tab or an idle page has no render loop.
async function mountCat() {
  const root = document.querySelector(".cat-lab"),
    cv = root.querySelector("canvas"),
    ctx = cv.getContext("2d");
  const [cpu, mem] = root.querySelectorAll("input"),
    [a, b] = root.querySelectorAll("output");
  const response = await fetch("assets/cat.glb");
  if (!response.ok || !ctx) return;
  const buf = await response.arrayBuffer();
  const n = new DataView(buf).getUint32(12, true),
    g = JSON.parse(new TextDecoder().decode(new Uint8Array(buf, 20, n)));
  function read(i) {
    const acc = g.accessors[i],
      v = g.bufferViews[acc.bufferView],
      off = 28 + n + (v.byteOffset || 0) + (acc.byteOffset || 0);
    return acc.type === "SCALAR"
      ? new Uint16Array(buf, off, acc.count)
      : new Float32Array(buf, off, 3 * acc.count);
  }
  const colors = g.materials.map((m) =>
    m.pbrMetallicRoughness.baseColorFactor
      .slice(0, 3)
      .map((c) => 255 * Math.pow(c, 1 / 2.2)),
  );
  const parts = g.nodes.map((node) => {
    const p = g.meshes[node.mesh].primitives[0],
      s = node.scale || [1, 1, 1],
      t = node.translation || [0, 0, 0];
    const pos = read(p.attributes.POSITION).map(
      (x, i) => 1000 * (x * s[i % 3] + t[i % 3]),
    );
    return {
      name: node.name,
      pos,
      view: new Float32Array(pos.length),
      idx: read(p.indices),
      color: colors[p.material],
    };
  });
  const W = cv.width,
    H = cv.height,
    depth = new Float32Array(W * H),
    img = ctx.createImageData(W, H),
    pix = img.data;
  let yaw = -0.31,
    drag = null,
    queued = false;
  function draw() {
    queued = false;
    const c = cpu.valueAsNumber,
      m = mem.valueAsNumber,
      co = Math.cos(yaw),
      si = Math.sin(yaw);
    const alertness = 0.24 + 0.76 * Math.min(1, c / 42),
      lift = Math.max(0, c - 50) * 0.09;

    depth.fill(-Infinity);
    pix.fill(0);
    for (const { name, pos, view: v, idx, color } of parts) {
      const eye = /^(eye|shine|pupil)/.test(name),
        dot = /^(shine|pupil)/.test(name),
        face = eye || /^(head|ear)/.test(name);
      const [id, k] = name.split("_"),
        isCpu = id === "CPU",
        value = isCpu ? c : m;
      const rgb =
        k === undefined
          ? color
          : +k < Math.round(value * 0.12)
            ? value >= 85
              ? [255, 114, 74]
              : colors[isCpu ? 1 : 3]
            : colors[2];
      for (let i = 0; i < pos.length; i += 3) {
        let x = pos[i],
          y = pos[i + 1],
          z = pos[i + 2];
        if (eye) {
          const mid = name.endsWith("L") ? 63 : 65;
          y = mid + (y - mid) * alertness;
        }
        if (dot) {
          x += (m - 67) * 0.054;
          z += 0.65 * (1 - Math.abs(m - 53) / 53);
        }
        if (face) y += lift;
        const u = x * co + z * si,
          w = -x * si + z * co;
        v[i] = W / 2 + u * 5.98;
        v[i + 1] = H / 2 - ((y - 44) * 0.99 - w * 0.141) * 5.98;
        v[i + 2] = ((y - 44) * 0.141 + w * 0.99) * 5.98;
      }
      for (let j = 0; j < idx.length; j += 3) {
        const i = 3 * idx[j],
          q = 3 * idx[j + 1],
          r = 3 * idx[j + 2],
          x = v[i],
          y = v[i + 1],
          z = v[i + 2];
        const dx = v[q] - x,
          dy = v[q + 1] - y,
          dz = v[q + 2] - z,
          ex = v[r] - x,
          ey = v[r + 1] - y,
          ez = v[r + 2] - z;
        // Cull back faces and interpolate depth inside each projected triangle.
        const det = dx * ey - dy * ex;
        if (det >= -0.00001) continue;
        const nx = dz * ey - dy * ez,
          ny = dx * ez - dz * ex,
          nz = -det,
          len = Math.sqrt(nx * nx + ny * ny + nz * nz);
        const light = Math.max(0, (-nx * 0.38 - ny * 0.72 + nz * 0.58) / len);
        const spec =
          Math.pow(Math.max(0, (-nx * 0.21 - ny * 0.4 + nz * 0.89) / len), 18) *
          23;
        const f = 0.6 + light * 0.59,
          h = spec + Math.pow(1 - nz / len, 3) * 24;
        const R = rgb[0] * f + h,
          G = rgb[1] * f + h,
          B = rgb[2] * f + h;
        const x0 = Math.max(0, Math.ceil(Math.min(x, v[q], v[r]))),
          x1 = Math.min(W - 1, Math.max(x, v[q], v[r]));
        const y0 = Math.max(0, Math.ceil(Math.min(y, v[q + 1], v[r + 1]))),
          y1 = Math.min(H - 1, Math.max(y, v[q + 1], v[r + 1]));
        for (let Y = y0; Y <= y1; Y++)
          for (let X = x0; X <= x1; X++) {
            const u = ((X - x) * ey - (Y - y) * ex) / det,
              t = ((Y - y) * dx - (X - x) * dy) / det;
            if (u < 0 || t < 0 || u + t > 1) continue;
            const d = z + u * dz + t * ez,
              off = Y * W + X;
            if (depth[off] >= d) continue;
            depth[off] = d;
            const p = off * 4;
            pix[p] = R;
            pix[p + 1] = G;
            pix[p + 2] = B;
            pix[p + 3] = 255;
          }
      }
    }
    ctx.putImageData(img, 0, 0);
  }
  function update() {
    a.value = cpu.value + "%";
    b.value = mem.value + "%";
    if (!queued) {
      queued = true;
      requestAnimationFrame(draw);
    }
  }

  for (const input of [cpu, mem]) input.addEventListener("input", update);
  cv.onpointerdown = (e) => {
    cv.setPointerCapture(e.pointerId);
    drag = [yaw, e.clientX];
  };
  cv.onpointermove = (e) => {
    if (drag) {
      yaw = drag[0] + ((e.clientX - drag[1]) * 4.8) / cv.clientWidth;
      update();
    }
  };
  cv.onlostpointercapture = () => {
    drag = null;
  };
  cv.onkeydown = (e) => {
    if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
    e.preventDefault();
    yaw += (e.key === "ArrowLeft" ? -1 : 1) * 0.25;
    update();
  };
  draw();
  root.querySelector("img").hidden = true;
  cv.hidden = false;
  root.querySelector(".cat-controls").hidden = false;
  root.querySelector(".cat-note").textContent =
    "左右拖动或按方向键旋转 · 模拟数据，不读取设备状态";
}
// Keep the still image when opened from disk or when the model is unavailable.
if (location.protocol !== "file:") mountCat().catch(() => {});
