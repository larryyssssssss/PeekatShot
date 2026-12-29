const $ = (id) => document.getElementById(id),
  html = (id, s) => ($(id).innerHTML = s),
  say = (s) => ($("message").textContent = s);
const groups = {
  截屏与标注: "capture region size rules scroll record",
  桌面与编辑: "menu quick pin edit history collage beauty export",
  识别与对话: "ocr table translate ai",
  引导与偏好设置:
    "intro general keys prefs pinprefs access providers translation chat",
};
let id = "capture",
  index = 0,
  trail = [],
  state = { keys0: defaultCaptureShortcut, general12: "开启" },
  timer,
  cancelDrawing,
  marks = [],
  redo = [],
  step = 0,
  frames = 1,
  seconds = 0,
  slots = [],
  picked = 0,
  count = 2,
  original = "",
  draft = "",
  tool = 0;
const isAnnotationPage = () => id === "capture" || id === "edit";
const drawActionIndex = () => isAnnotationPage() ? Math.max(0, tool - 1) : tool;
function readLastShape() {
  try {
    return localStorage.getItem("peekatshot.guide.shape") === "ellipse" ? 1 : 0;
  } catch {
    return 0;
  }
}
let lastShape = readLastShape();
const raw =
  "Lake District\n\nWeekend itinerary\n09:30   Lakeside walk\n14:00   Forest trail\nhello@example.com";
const panel = () => pages[id],
  val = (i, d = "") => state[id + i] ?? d;
const esc = (s) =>
  String(s)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll('"', "&quot;");
function list() {
  let q = $("search").value.trim().toLowerCase();
  html(
    "list",
    Object.entries(groups)
      .map(([group, keys]) => {
        let rows = keys
          .split(" ")
          .map((k) => {
            let p = pages[k],
              matches = p.actions
                .map(([a], i) =>
                  !q || a.toLowerCase().includes(q) ||
                    (a === "马赛克 6" && ["更多贴纸", ...mosaicStyles.map(({ name }) => name)].some((name) => name.includes(q)))
                    ? `<button onclick="go('${k}',${i})" class="${id === k && i === index ? "active" : ""}">${a}</button>`
                    : "",
                )
                .join("");
            if (q && !p.name.toLowerCase().includes(q) && !matches) return "";
            return (
              `<button class="${k === id ? "active" : ""}" onclick="go('${k}')"><span>${p.actions.length}</span>${p.name}</button>` +
              (q
                ? matches
                : k === id
                  ? `<details><summary>控件清单</summary>${matches}</details>`
                  : "")
            );
          })
          .join("");
        return rows ? "<small>" + group + "</small>" + rows : "";
      })
      .join("") || "<p>没有匹配项</p>",
  );
}
function changesHTML(rows) {
  return rows
    .map(
      ([v, a, b, c]) =>
        `<b>${v}</b><p>${a ? "<del>" + a + "</del><br>" : ""}${b}</p><code>${c}</code>`,
    )
    .join("");
}
function explain(k, i) {
  let p = pages[k],
    [a, b, c, d] = p.actions[i],
    rows = changes[(k === "edit" ? "capture" : k) + "/" + a] || [];
  let purpose = ["capture", "edit"].includes(k)
    ? intents[pages.capture.actions.indexOf(p.actions[i])]
    : null;
  const isMosaic = a === "马赛克 6";
  const source = isMosaic
    ? "Sources/SnapPin/Capture/CaptureToolbarView.swift · Sources/SnapPinCore/MosaicSticker.swift"
    : `Sources/SnapPin/${p.file}.swift`;
  html(
    "info",
    `<small>${p.name}　/　当前工作区</small><h1>${a}</h1><b>当前需求</b><p>${purpose || p.goal}</p><h3>如何操作</h3><p>${b}</p><h3>实现与边界</h3><p>${c}</p><h3>原型反馈</h3><p>${isMosaic ? "在示例图中拖框预览选中的贴纸，可撤销。在 Mac 应用中可以点选已有遮挡再修改。" : d[0] === ">" ? "进入「" + pages[d.slice(1)].name + "」。" : d === "shape" ? "在选项里切换方框或椭圆，拖动画出形状。浏览器保存示例中的选择。" : d === "draw" ? "在图中操作，试用后可撤销。文字吸附和图层处理为简化演示。" : d[0] === "=" ? d.slice(1) : "通过示例状态预览操作。实际效果以 Mac 应用为准。"}</p><small>源码位置</small><br><code>${source}</code><details><summary>版本变更　${rows.length}</summary>${changesHTML(rows) || "<p>以当前工作区为记录起点，暂无已核对的更早差异。</p>"}</details>${k !== id ? '<button onclick="explain(id,index)">查看当前页面说明 →</button>' : ""}`,
  );
  const steps = $("info").querySelector("h3 + p");
  const shortcut = document.createElement("p");
  shortcut.textContent = escapeHelp;
  steps?.after(shortcut);
  $("info").scrollTop = 0;
}
function go(k, i = 0, back = false) {
  if (k === "edit" && id !== "edit") {
    original = marks.slice();
    state.from = id === "pin" || id === "scroll" ? id : "history";
  }
  if (!back && k !== id && !$("window").hidden) trail.push([id, index]);
  document.onkeydown = null;
  clearInterval(timer);
  cancelDrawing = null;
  moreMosaicOpen = false;
  $("window").hidden = false;
  id = k;
  index = i;
  tool = isAnnotationPage() ? (panel().actions[i][3] === "draw" ? i + 1 : lastShape) : 0;
  $("search").value = "";
  list();
  $("crumb").textContent = panel().name;
  $("heading").textContent = "PeekatShot　·　" + panel().name;
  $("photo").hidden = !panel().photo;
  if (id === "record") {
    seconds = 0;
    startTimer();
  }
  scene();
  controls();
  explain(id, index);
  say(panel().actions[i][1]);
  document.querySelector("article").scrollTop = 0;
}
$("search").oninput = list;
function leavePage() {
  if (id === "edit" && Array.isArray(original)) marks = original.slice();
  if (id === "rules") {
    for (let n = 2; n <= 12; n++) state["rules" + n] = state["saved" + n];
  }
  if (id === "capture" || id === "region") {
    marks = [];
    redo = [];
    delete state.rect;
  }
  const previous = trail.pop();
  if (previous) {
    go(previous[0], previous[1], true);
  } else {
    clearInterval(timer);
    document.onkeydown = null;
    $("window").hidden = true;
    say("已退出示例 · 从左侧功能目录选择页面");
  }
}
$("back").onclick = leavePage;
document.addEventListener("keydown", (event) => {
  if (event.key !== "Escape" || event.defaultPrevented || event.isComposing ||
      event.metaKey || event.ctrlKey || event.altKey || event.shiftKey ||
      $("modal").open || document.onkeydown) return;
  event.preventDefault();
  if (event.repeat || $("window").hidden) return;
  if (moreMosaicOpen) {
    moreMosaicOpen = false;
    options();
    document.querySelector("#options [aria-expanded]")?.focus();
  } else if (cancelDrawing?.()) {
    say("已取消本次绘制");
  } else if (id === "pin" && $("pin-text-demo")?.querySelector("select")) {
    pinTextDemo();
    $("pin-text-demo").querySelector("button").focus();
  } else {
    leavePage();
  }
});
$("reset").onclick = () => {
  color = "#e55335";
  width = 6;
  mosaicMode = 0;
  mosaicWidth = 12;
  moreMosaicOpen = false;
  serial = 1;
  fill = false;
  label = "重点";
  state = {};
  marks = [];
  redo = [];
  frames = 1;
  step = 0;
  slots = [];
  count = 2;
  draft = "";
  original = "";
  go(id);
};
$("mode").onclick = () => {
  $("mode").textContent = document.body.classList.toggle("wide")
    ? "显示功能说明"
    : "专注体验";
};
$("photo").onclick = () => {
  html(
    "content",
    '<p>仓库真机截图 · 供对照，可能早于开发版</p><img alt="应用界面" src="images/' +
      panel().photo +
      '.webp">',
  );
  $("modal").showModal();
};
$("timeline").onclick = () => {
  html(
    "content",
    '<h2>已核对的功能变化</h2><div id="log">' +
      Object.entries(changes)
        .map(([key, r]) => {
          let [k, a] = key.split("/");
          const action = pages[k]?.actions.findIndex((x) => x[0] === a) ?? -1;
          const title = (pages[k]?.name ?? (k === "recent" ? "最近截图速览" : k === "more" ? "更多工具" : k)) + " / " + a;
          if (action < 0) return `<section><b>${title}</b>${changesHTML(r)}</section>`;
          return `<button onclick="$('modal').close();go('${k}',${action})">${title}<br>${changesHTML(r)}</button>`;
        })
        .join("") +
      "</div>",
  );
  $("modal").showModal();
};
function toolbarLabel(label) {
  const badges = {
    "向 AI 提问 A": ["向 ", "AI", " 提问 A", "#b46bf2"],
    "OCR 识字 O": ["", "OCR", " 识字 O", "#168599"],
  };
  const badge = badges[label];
  if (!badge) return label;
  const [prefix, text, suffix, color] = badge;
  return prefix + '<b style="font-size:15px;color:' + color + '">' + text + "</b>" + suffix;
}
function controls() {
  const ls = $("list").querySelectorAll("details button");
  ls.forEach((b, i) => b.classList.toggle("active", i === index));
  html(
    "buttons",
    panel()
      .actions.map(
        ([a, , , d], i) =>
          `<button class="${i === index ? "active" : ""}" onclick="act(${i})">${a === "画笔 4" ? '<img src="../Sources/SnapPin/ToolbarIcons/wood-pencil.png" alt="" width="22" height="22" style="vertical-align:middle;margin-right:4px" onerror="this.hidden=true">' : ""}${toolbarLabel(a)}${val(i) && d !== "draw" ? " · " + esc(val(i)) : ""}</button>`,
      )
      .join(""),
  );
  html("options", "");
  if (["capture", "edit"].includes(id)) options();
}
const sample = document.createElement("canvas");
sample.width = 900;
sample.height = 450;
function base() {
  let c = sample.getContext("2d");
  c.fillStyle = "#fffdf5";
  c.fillRect(0, 0, 900, 450);
  c.fillStyle = "#bfded7";
  c.fillRect(0, 0, 410, 450);
  c.fillStyle = "#fff4cd";
  c.beginPath();
  c.arc(280, 108, 61, 0, 7);
  c.fill();
  function poly(color, points) {
    c.fillStyle = color;
    c.beginPath();
    points.forEach(([x, y]) => c.lineTo(x, y));
    c.fill();
  }
  poly("#82b9ae", [
    [0, 130],
    [90, 184],
    [198, 120],
    [330, 219],
    [410, 160],
    [410, 450],
    [0, 450],
  ]);
  poly("#397c79", [
    [0, 172],
    [96, 212],
    [225, 263],
    [410, 190],
    [410, 450],
    [0, 450],
  ]);
  poly("#8dcac1", [
    [0, 262],
    [410, 262],
    [410, 450],
    [0, 450],
  ]);
  for (let i = 0; i < 44; i++) {
    c.fillStyle = "#e0f4dd88";
    c.fillRect(10 + ((i * 71) % 370), 270 + ((i * 13) % 172), 12 + (i % 23), 2);
  }
  for (let i = 0; i < 24; i++) {
    let x = i * 17,
      h = 135 + 55 * Math.sin(i * 0.33) + 55 * Math.cos(i * 0.22);
    poly("#154f4b", [
      [x - 35, 450],
      [x, 450 - h],
      [x + 35, 450],
    ]);
  }
  c.fillStyle = "#eef0ed";
  c.beginPath();
  c.roundRect(442, 227, 388, 110, 18);
  c.fill();
  for (let [size, y, t] of [
    ["bold 17px monospace", 75, "FIELD NOTES    /    03"],
    ["bold 51px Georgia", 152, "Lake District"],
    ["24px Georgia", 200, "Weekend itinerary"],
    ["22px sans-serif", 268, "09:30     Lakeside walk"],
    ["22px sans-serif", 312, "14:00     Forest trail"],
    ["20px monospace", 394, "hello@example.com"],
  ]) {
    c.font = size;
    c.fillStyle = "#164f48";
    c.fillText(t, 466, y);
  }
}
base();
let color = "#e55335",
  width = 6,
  mosaicMode = 0,
  mosaicWidth = 12,
  moreMosaicOpen = false,
  fill = false,
  label = "重点",
  serial = 1;
const mosaicWidths = [8, 12, 18, 26, 38];
const mosaicImagePath = (key) => `../Sources/SnapPinCore/MosaicStickers/${key}.png`;
const mosaicImages = new Map(mosaicStyles.filter(({ background }) => background).map(({ key }) => {
  const img = new Image();
  img.onload = () => paint();
  img.src = mosaicImagePath(key);
  return [key, img];
}));
function selectMosaicStyle(index) {
  mosaicMode = index;
  moreMosaicOpen = false;
  options();
  explain(id, drawActionIndex());
  say(`已选${mosaicStyles[index].name}，请拖框覆盖示例邮箱`);
}
function toggleMosaicPicker() {
  moreMosaicOpen = !moreMosaicOpen;
  options();
  $("moreMosaic").focus();
}
function mosaicStyleButton(i) {
  const { key, name, background } = mosaicStyles[i];
  const active = mosaicMode === i;
  const icon = background
    ? `<img class="mosaic-swatch" alt="" style="background:${background}" src="${mosaicImagePath(key)}">`
    : name;
  return `<button class="${active ? "active" : ""}" aria-label="${name}" title="${name}" aria-pressed="${active}" onclick="selectMosaicStyle(${i})">${icon}</button>`;
}
function selectShape(shape) {
  lastShape = tool = shape;
  try {
    localStorage.setItem("peekatshot.guide.shape", shape === 1 ? "ellipse" : "rectangle");
  } catch {
    // The example still remembers the choice for this page session.
  }
  index = 0;
  controls();
  explain(id, index);
  say("已选" + (shape === 1 ? "椭圆" : "方框") + " · 拖动绘制");
}
function options() {
  if (tool === 5) {
    const moreActive = mosaicMode >= mosaicQuickStyleCount;
    const selected = mosaicStyles[mosaicMode];
    html("options", `<div class="row mosaic-controls">${mosaicStyles.slice(0, mosaicQuickStyleCount).map((_, i) => mosaicStyleButton(i)).join("")}
      <button id="moreMosaic" class="${moreActive ? "active" : ""}" aria-expanded="${moreMosaicOpen}" onclick="toggleMosaicPicker()">${moreActive ? `<img class="mosaic-swatch" alt="${selected.name}" src="${mosaicImagePath(selected.key)}"> ` : ""}更多贴纸</button>
      <div class="row" role="group" aria-label="马赛克尺寸">${mosaicWidths.map((size, i) =>
        `<button class="mosaic-size ${size === mosaicWidth ? "active" : ""}" aria-label="马赛克尺寸 ${i + 1} 档" aria-pressed="${size === mosaicWidth}" onclick="mosaicWidth=${size};options()"><span style="--dot:${7 + i * 3}px"></span></button>`).join("")}</div></div>
      ${moreMosaicOpen ? `<div class="mosaic-picker" role="group" aria-label="更多贴纸">${mosaicStyles.slice(mosaicQuickStyleCount).map((_, i) => mosaicStyleButton(i + mosaicQuickStyleCount)).join("")}</div>` : ""}`);
    return;
  }
  moreMosaicOpen = false;
  const shapeOptions = tool < 2
    ? ["方框", "椭圆"].map((name, i) =>
        `<button class="${tool === i ? "active" : ""}" aria-pressed="${tool === i}" onclick="selectShape(${i})">${name}</button>`,
      ).join("")
    : "";
  html(
    "options",
    shapeOptions + `颜色 <input type=color aria-label="标注颜色" value="${color}" oninput="color=this.value">` +
      ` 大小 <input aria-label="大小" type=range min=2 max=22 value="${width}" oninput="width=+this.value">` +
      (tool < 2
        ? `<button onclick="fill=!fill;options()">${fill ? "实心" : "描边"}</button>`
        : "") +
      (tool === 6
        ? `<input aria-label="标注文字" value="${esc(label)}" oninput="label=this.value">`
        : "") +
      (tool === 7
        ? `下一序号<input type=number min=1 style="width:60px" value="${serial}" oninput="serial=+this.value">`
        : ""),
  );
}
const layer = document.createElement("canvas");
layer.width = 900;
layer.height = 450;
function paint(extra) {
  const canvas = $("art");
  if (!canvas) return;
  let ctx = canvas.getContext("2d"),
    c = layer.getContext("2d");
  ctx.drawImage(sample, 0, 0);
  c.clearRect(0, 0, 900, 450);
  for (let m of extra ? [...marks, extra] : marks) {
    let { t, x, y, u, v, path, w, col, s, txt, num, solid } = m,
      dx = u - x,
      dy = v - y,
      a = Math.min(x, u),
      b = Math.min(y, v),
      l = Math.abs(dx),
      h = Math.abs(dy);
    c.save();
    c.fillStyle = c.strokeStyle = col;
    c.lineWidth = w;
    c.lineCap = "round";
    c.beginPath();
    if (t === 0 || t === 1) {
      if (t) c.ellipse(x + dx / 2, y + dy / 2, l / 2, h / 2, 0, 0, 7);
      else c.rect(a, b, l, h);
      solid ? c.fill() : c.stroke();
    }
    if (t === 2 || t === 9) {
      c.moveTo(x, y);
      c.lineTo(u, v);
      let angle = Math.atan2(dy, dx);
      if (t === 2)
        for (let z of [-0.5, 0.5]) {
          c.moveTo(u, v);
          c.lineTo(u - 24 * Math.cos(angle + z), v - 24 * Math.sin(angle + z));
        }
      else {
        c.font = "22px monospace";
        c.fillText(Math.round(Math.hypot(dx, dy)) + " px", a, b - 8);
      }
      c.stroke();
    }
    if ([3, 4, 10].includes(t)) {
      if (t === 10) c.globalCompositeOperation = "destination-out";
      if (t === 4) c.globalAlpha = 0.36;
      c.lineWidth = w * (t === 3 ? 1 : 5);
      c.moveTo(x, y);
      path.forEach((p) => c.lineTo(...p));
      c.stroke();
    }
    if (t === 5 && h && l) {
      c.rect(a, b, l, h);
      c.clip();
      if (s === 0) {
        const cell = Math.max(1, w / 2);
        for (let j = 0; j < h / cell; j++)
          for (let i = 0; i < l / cell; i++) {
            const gray = 175 + ((i * 23 + j * 17 + i * j * 13) % 55);
            c.fillStyle = "rgb(" + [gray, gray, gray].join(",") + ")";
            c.fillRect(a+i*cell, b+j*cell, cell+1, cell+1);
          }
      } else if (s === 1) {
        const range = w / 38;
        const gradient = c.createLinearGradient(a + l * (1 - range) / 2, b + h * (1 - range) / 2,
          a + l * (1 + range) / 2, b + h * (1 + range) / 2);
        gradient.addColorStop(0,"#d6dbe6");
        gradient.addColorStop(1,"#c4ccd9");
        c.fillStyle = gradient;
        c.fillRect(a,b,l,h);
      } else {
        const { key, background } = mosaicStyles[s];
        c.fillStyle = background;
        c.fillRect(a, b, l, h);
        const image = mosaicImages.get(key);
        if (image.complete && image.naturalWidth) {
          const size = w * 2;
          const columns = Math.max(1, Math.floor(l / size));
          const rows = Math.max(1, Math.floor(h / size));
          const cellWidth = l / columns;
          const cellHeight = h / rows;
          const side = Math.min(size, cellWidth, cellHeight) * 0.85;
          for (let row = 0; row < rows; row++) {
            for (let column = 0; column < columns; column++) {
              c.drawImage(image, a + (column + 0.5) * cellWidth - side / 2,
                b + (row + 0.5) * cellHeight - side / 2, side, side);
            }
          }
        }
      }
    }
    if (t === 6) {
      c.font = "bold " + (18 + w * 2) + "px sans-serif";
      c.fillText(txt, x, y);
    }
    if (t === 7) {
      c.arc(x, y, 15 + w, 0, 7);
      c.fill();
      c.fillStyle = "white";
      c.textAlign = "center";
      c.font = "bold 20px sans-serif";
      c.fillText(num, x, y + 7);
    }
    if (t === 8) {
      c.fillStyle = "#00192199";
      c.rect(0, 0, 900, 450);
      c.rect(a, b, l, h);
      c.fill("evenodd");
    }
    c.restore();
  }
  ctx.drawImage(layer, 0, 0);
  if (
    state.rect &&
    ["capture", "region"].includes(id) &&
    !(extra && id === "region")
  ) {
    let [x, y, u, v] = state.rect;
    ctx.strokeStyle = "#1284ff";
    ctx.lineWidth = 3;
    ctx.strokeRect(x, y, u - x, v - y);
  }
}
function drawing() {
  let el = $("art"),
    m;
  function point(e) {
    let r = el.getBoundingClientRect();
    return [
      ((e.clientX - r.left) * 900) / r.width,
      ((e.clientY - r.top) * 450) / r.height,
    ];
  }
  const card = [442, 227, 830, 337];
  const overCard = (x, y) => x >= card[0] - 5 && x <= card[2] + 5 && y >= card[1] - 5 && y <= card[3] + 5;
  el.onpointerdown = (e) => {
    el.setPointerCapture(e.pointerId);
    let [x, y] = point(e);
    m = {
      x,
      y,
      u: x,
      v: y,
      path: [[x, y]],
      t: tool,
      w: tool === 5 ? mosaicWidth : width,
      col: id === "region" ? "#1284ff" : color,
      s: mosaicMode,
      txt: label,
      num: serial,
      solid: id !== "region" && fill,
    };
    explain(id, id === "region" && overCard(x, y) ? 1 : drawActionIndex());
  };
  el.onpointermove = (e) => {
    if (!m) {
      if (id === "region" && (!state.rect || state.rect === card)) {
        const hover = overCard(...point(e)) ? card : undefined;
        if (hover !== state.rect) {
          state.rect = hover;
          paint();
          say(hover ? "单击选中整块行程卡片" : panel().actions[0][1]);
        }
      }
      return;
    }
    [m.u, m.v] = point(e);
    m.path.push([m.u, m.v]);
    paint(m);
  };
  el.onpointerup = () => {
    if (!m) return;
    if (id === "region") {
      state.rect = overCard(m.x, m.y) && Math.hypot(m.x - m.u, m.y - m.v) < 6
        ? [...card] : [m.x, m.y, m.u, m.v];
      paint();
    } else {
      marks.push(m);
      redo = [];
      if (tool === 7) {
        serial++;
        options();
      }
    }
    say(
      id === "region"
        ? "已框选 · 点击进入标注"
        : "已应用" + panel().actions[drawActionIndex()][0] + " · 可撤销",
    );
    m = null;
  };
  cancelDrawing = () => {
    if (!m) return false;
    m = null;
    paint();
    return true;
  };
  el.onpointerleave = () => {
    if (id === "region" && !m && state.rect === card) {
      delete state.rect;
      paint();
    }
  };
  el.onpointercancel = cancelDrawing;
}
let historyGrid = true, historyExpanded = false, historyZoom = 1;
const demoFilters = {history: {}};
const demoStars = {history: new Set([0])};
const demoApps = ["全部应用", "旅行笔记", "湖畔日历"];
const demoDates = ["全部", "今天", "近 7 天", "近 30 天"];
const demoApp = i => demoApps[1 + i % 2];
function matchesDemo(i, name, query) {
  const f = demoFilters[id];
  const fields = [name, demoApp(i), "截图", i ? "720×360" : "900×450"].join(" ").toLowerCase();
  return (!f.favoritesOnly || demoStars[id].has(i)) &&
    (!f.appFilter || demoApp(i) === demoApps[f.appFilter]) &&
    (!f.dateFilter || [0, 3, 10, 35][i % 4] < [Infinity, 1, 7, 30][f.dateFilter]) &&
    query.toLowerCase().replace(/(\d)x(?=\d)/g, "$1×").trim().split(/\s+/).every(term => fields.includes(term));
}
function showFilterState() {
  const f = demoFilters[id];
  $("filter-state").textContent = [demoDates[f.dateFilter || 0], demoApps[f.appFilter || 0],
    f.favoritesOnly ? "仅看收藏" : "全部截图"].join(" · ");
}
function scene() {
  let art =
      '<canvas width="900" height="450" id="art" aria-label="湖区行程示例图"></canvas>',
    s = "";
  if (["capture", "region", "edit", "quick", "beauty"].includes(id))
    s = art;
  if (id === "pin") s = '<div id="pin-stage">' + art + '</div>' +
    '<div id="pin-rail" role="toolbar" aria-label="贴图操作"></div>' +
    '<section id="pin-text-demo" aria-label="划词交互示例" hidden></section>';
  if (id === "ocr")
    s =
      (val(0) === "隐藏" ? "" : art) +
      '<textarea id="text" aria-label="识别文字" oninput="draft=this.value">' +
      esc(draft || raw) +
      '</textarea><div id="findbox"></div>';
  if (id === "translate")
    s =
      (val(1) === "收起"
        ? ""
        : '<textarea id="text" aria-label="原文">' +
          esc(draft || raw) +
          "</textarea>") +
      '<p id="translation">湖区 · 周末行程\n\n09:30 湖边散步　14:00 森林小径</p>';
  if (id === "table") s = '<pre id="table"></pre>';
  if (id === "ai")
    s =
      '<div id="sessions">' +
      (val(0) === "展开" ? "示例会话 · 周末行程" : "") +
      '</div><p id="reply">演示对话 · 未连接模型</p><input id="question" placeholder="问问这张行程单…" onkeydown="if(event.key===\'Enter\')act(7)">';
  if (id === "size")
    s =
      '宽 <input id="w" type=number min=1 value=900 style="width:95px"> 高 <input id="h" type=number min=1 value=450 style="width:95px"> px';
  if (id === "export") s = exportDemo();
  if (id === "scroll") s = `<div id="scroll-stage" style="position:relative;height:236px;background:#a6b5b2;border-radius:8px;overflow:hidden">
    <div style="position:absolute;inset:10px 36% 10px 12px;background:white;border:2px solid #069dc2;padding:14px;text-align:left;line-height:2">湖区徒步计划<br>09:30 湖边散步<br>14:00 森林小径</div>
    <div id="scroll-panel" style="position:absolute;right:8px;top:12px;width:min(176px,94%);padding:10px;background:#20282e;color:white;border-radius:10px">
      <div id="scroll-grip" style="cursor:grab;user-select:none;touch-action:none;padding:4px;font-weight:600">✥　滚动长截图</div>
      <div id="frames" style="padding:8px;overflow-wrap:anywhere;font-size:12px"></div>
      <div style="display:flex;gap:4px;justify-content:center"><button id="scroll-manual" onclick="act(frames>1?5:2)">手动滚动</button><button id="scroll-auto" onclick="act(3)">自动滚动</button></div>
      <div style="display:flex;gap:4px;justify-content:center;margin-top:8px"><button onclick="act(13)">编辑</button><button onclick="act(9)">保存</button><button onclick="act(7)">复制</button></div>
    </div></div>`;
  if (id === "record") s = '<h1 id="clock">● 00:00</h1>';
  if (id === "intro")
    s =
      "<h2>" +
      ["欢迎使用 PeekatShot", "系统权限", "快捷键", "翻译与 AI"][step] +
      "</h2>第 " +
      (step + 1) +
      " 步 / 共 4 步";
  if (id === "history")
    s = '<input id="history-query" type="search" aria-label="搜索历史" placeholder="搜索示例历史" oninput="filterHistory()">' +
      ' <button title="打开文件夹" onclick="say(&quot;已模拟打开截图目录&quot;)">打开文件夹</button>' +
      ' <button id="history-layout" onclick="historyGrid=!historyGrid;historyExpanded=false;filterHistory()"></button><div id="results"></div>';
  if (id === "rules")
    s = '<input placeholder="自定义词，以逗号分隔" aria-label="自定义词">';
  if (id === "collage") s = '<div id="tiles"></div>';
  if (id === "translation") s = '<p id="queue"></p>';
  if (id === "keys") s = "<p>点击动作后按组合键 · Backspace 清除</p>";
  if (id === "beauty")
    s =
      '<div id="frame" style="position:relative">' +
      s +
      '<b id="water" style="position:absolute;pointer-events:none"></b></div><input id="signature" placeholder="水印文字" oninput="decorate()">';
  if (id === "history") s = '<p id="filter-state"></p>' + s;
  html("scene", s);
  paint();
  if (["capture", "edit", "region"].includes(id)) drawing();
  else if ($("art")) $("art").style.cursor = "default";
  if (id === "history") filterHistory();
  if (id === "table") table("表格预览");
  if (id === "size")
    for (let key of ["w", "h"]) $(key).oninput = () => ratio(key);
  if (id === "rules" && !state.rules2) rules(false);
  if (id === "scroll") {
    const grip = $("scroll-grip"), hud = $("scroll-panel"), stage = $("scroll-stage");
    hud.onpointerenter = () => clearInterval(timer);
    grip.onpointerdown = (event) => {
      if (event.button !== 0) return;
      explain("scroll", 12);
      const x = event.clientX - hud.offsetLeft, y = event.clientY - hud.offsetTop;
      grip.setPointerCapture(event.pointerId);
      grip.onpointermove = (move) => {
        if (!grip.hasPointerCapture(move.pointerId)) return;
        hud.style.left = Math.max(0, Math.min(stage.clientWidth - hud.offsetWidth, move.clientX - x)) + "px";
        hud.style.top = Math.max(0, Math.min(stage.clientHeight - hud.offsetHeight, move.clientY - y)) + "px";
      };
    };
    grip.ondblclick = () => { hud.style.left = ""; hud.style.top = "12px"; };
  }
  if (id === "pin") {
    dragPin();
    renderPinRail();
    $("pin-text-demo").hidden = true;
  }
  if (id === "rules")
    $("scene").querySelector("input").onfocus = () => explain(id, 12);
  $("scene").onfocusin = id === "size" ? () => explain(id, 0) : null;
  if (id === "ai") $("question").onfocus = () => explain(id, 7);
  if (id === "beauty") $("signature").onfocus = () => explain(id, 6);
  decorate();
}
function exportDemo() {
  const labels = pages.export.actions.map(([label]) => label);
  const select = (i, options) => `<select id="export-${i}" onchange="refreshExportDemo(${i})">${options.map(option => `<option>${option}</option>`).join("")}</select>`;
  const input = (i, value, step = 1) => `<input id="export-${i}" type="number" min="${step}" step="${step}" value="${value}" style="width:7em" oninput="refreshExportDemo(${i})">`;
  const row = (i, control, hidden = false) => `<p id="export-row-${i}" ${hidden ? "hidden" : ""}><label for="export-${i}">${labels[i]} </label>${control}</p>`;
  return '<details id="export-options"><summary id="export-8" onclick="explain(\'export\',8)">导出选项</summary>' +
    `<p><label>宽度 ${input(1, 900)}</label> × <label>高度 ${input(2, 450)}</label><br>
      <label><input id="export-0" type="checkbox" checked onchange="refreshExportDemo(0)"> 锁定比例</label>
      <button id="export-9" type="button" onclick="refreshExportDemo(9)">恢复原尺寸</button></p>` +
    row(3, select(3, ["完整保留并补边", "裁剪填满"]), true) +
    row(4, select(4, ["不限", "256 KB", "1 MB", "自定义"])) +
    row(5, input(5, 128, 0.001), true) + row(6, select(6, ["KB", "MB"]), true) +
    row(7, select(7, ["PNG", "JPEG", "TIFF"])) + "</details>" +
    '<output id="export-summary" aria-live="polite">900 × 450 像素 · PNG · 交互演示</output>';
}
function refreshExportDemo(control) {
  const field = (i) => $("export-" + i);
  if (control === 1 || control === 2) field(0).dataset.anchor = control;
  if (control === 9) {
    field(1).value = 900;
    field(2).value = 450;
    field(0).checked = true;
    field(0).dataset.anchor = 1;
  }
  const locked = field(0).checked, limit = field(4).selectedIndex;
  if (locked && [0, 1, 2].includes(control)) {
    const anchor = +(field(0).dataset.anchor || 1);
    const value = field(anchor).valueAsNumber;
    if (value > 0) field(anchor === 1 ? 2 : 1).value = Math.max(1, Math.round(value * (anchor === 1 ? 0.5 : 2)));
  }
  const visible = { 3: !locked, 5: limit === 3, 6: limit === 3 };
  for (const [i, show] of Object.entries(visible)) $("export-row-" + i).hidden = !show;
  if (control === 4 && limit && field(7).dataset.previous === undefined) {
    field(7).dataset.previous = field(7).value;
    field(7).value = "JPEG";
  } else if (control === 4 && !limit && field(7).dataset.previous !== undefined) {
    field(7).value = field(7).dataset.previous;
    delete field(7).dataset.previous;
  }
  const width = field(1).valueAsNumber, height = field(2).valueAsNumber;
  const formattedLimit = limit === 3 ? field(5).value + " " + field(6).value : field(4).value;
  $("export-summary").textContent = Number.isInteger(width) && Number.isInteger(height) && width > 0 && height > 0 && (limit !== 3 || +field(5).value > 0)
    ? `${width} × ${height} 像素 · ${field(7).value}${limit ? " · 上限 " + formattedLimit : ""} · 交互演示`
    : "请输入正数";
  index = control;
  explain("export", control);
}
function ratio(key) {
  let [a, b] = val(0).split(":").map(Number);
  if (b) {
    let target = key === "w" ? "h" : "w";
    $(target).value = Math.max(
      1,
      Math.round($(key).value * (key === "w" ? b / a : a / b)),
    );
  }
}
const historyExamples = [
  ["Lake District · 900×450", "annotate"],
  ["Forest trail · 720×360", "region"],
];
function historyRows() {
  return historyExamples.map(([name, asset], i) => ({name, asset, i}))
    .filter(({name, i}) => matchesDemo(i, name, $("history-query").value) && !state["removed" + i]);
}
function selectHistory(i, event) {
  if (event?.shiftKey && picked >= 0) {
    for (const row of historyRows())
      if (row.i >= Math.min(i, picked) && row.i <= Math.max(i, picked)) state["sel" + row.i] = true;
  } else if (event?.metaKey) {
    state["sel" + i] = !state["sel" + i];
  } else {
    for (const row of historyRows()) state["sel" + row.i] = row.i === i;
  }
  picked = i;
  historyZoom = 1;
  filterHistory();
}
function filterHistory() {
  showFilterState();
  $("history-layout").textContent = historyGrid ? "切换到列表" : "切换到网格";
  const rows = historyRows();
  if (!rows.some(row => row.i === picked)) picked = rows[0]?.i ?? -1;
  const current = rows.find(row => row.i === picked);
  if (!current) {
    html("results", "<p>没有匹配的历史记录</p>");
    return;
  }
  const cards = rows.map(({name, asset, i}) =>
    `<button aria-pressed="${picked === i || !!state["sel" + i]}" class="${state["sel" + i] || picked === i ? "active" : ""}" onclick="selectHistory(${i},event)" style="min-width:0"><img alt="" src="images/${asset}.webp" style="width:${historyGrid ? "100%" : "50px"};height:${historyGrid ? "66px" : "32px"};object-fit:contain">${demoStars.history.has(i) ? "★ " : ""}${name} · ${demoApp(i)}</button>`
  ).join("");
  html("results", `<div style="display:flex;flex-wrap:wrap;gap:12px;margin-top:10px">
    ${historyExpanded ? "" : `<div id="history-results-grid" aria-label="${historyGrid ? "截图网格" : "截图列表"}" style="flex:1 1 218px;display:grid;gap:6px;align-content:start;grid-template-columns:${historyGrid ? "repeat(auto-fill,minmax(100px,1fr))" : "1fr"}">${cards}</div>`}
    <section style="flex:1 1 210px;min-width:0">
      <button onclick="historyExpanded=!historyExpanded;historyZoom=1;filterHistory()">${historyExpanded ? "返回浏览" : "展开预览"}</button>
      <button aria-label="缩小" onclick="historyZoom=Math.max(1,historyZoom-0.25);filterHistory()">−</button>
      <button onclick="historyZoom=1;filterHistory()">适应</button>
      <button aria-label="放大" onclick="historyZoom=Math.min(4,historyZoom+0.25);filterHistory()">＋</button>
      <div style="max-height:360px;overflow:auto"><img alt="${current.name} 预览" src="images/${current.asset}.webp" style="display:block;width:${historyZoom * 100}%;max-width:none"></div>
    </section></div>`);
}
document.addEventListener("keydown", event => {
  if (id !== "history" || $("window").hidden || $("modal").open || event.defaultPrevented ||
      event.isComposing || event.target.closest("input,textarea,[contenteditable]") ||
      picked < 0 || event.ctrlKey || event.altKey || event.shiftKey) return;
  if (event.metaKey && event.key.toLowerCase() === "c") {
    event.preventDefault();
    say("已模拟复制图片");
  } else if (!event.metaKey && event.key === "Enter" && !event.target.closest("button")) {
    event.preventDefault();
    go("pin");
  } else if (!event.metaKey && event.key === " " && !event.target.closest("button")) {
    event.preventDefault();
    historyExpanded = !historyExpanded;
    historyZoom = 1;
    filterHistory();
  } else if (!event.metaKey) {
    const grid = $("history-results-grid");
    const columns = historyGrid && grid ? getComputedStyle(grid).gridTemplateColumns.split(" ").length : 1;
    const offset = {ArrowUp: -columns, ArrowDown: columns, ArrowLeft: historyGrid ? -1 : 0, ArrowRight: historyGrid ? 1 : 0}[event.key];
    if (!offset) return;
    event.preventDefault();
    const rows = historyRows();
    const index = rows.findIndex(row => row.i === picked);
    selectHistory(rows[Math.max(0, Math.min(rows.length - 1, index + offset))].i);
  }
});
function clearDemoHistory(includeStars) {
  for (const i of [0, 1]) {
    if (includeStars || !demoStars.history.has(i)) state["removed" + i] = true;
  }
  filterHistory();
  $("modal").close();
}
function rules(all) {
  for (let i = 2; i <= 12; i++)
    state["rules" + i] = all || i !== 8 ? "启用" : "停用";
}
function table(v) {
  $("table").textContent =
    v === "Markdown"
      ? "| 时间 | 行程 |\n|---|---|\n|09:30|Lakeside walk|\n|14:00|Forest trail|"
      : ["时间@行程", "09:30@Lakeside walk", "14:00@Forest trail"]
          .join("\n")
          .replaceAll("@", v === "CSV" ? "," : "\t");
}
function renderPinRail(selection = false) {
  const rail = $("pin-rail");
  const shortcuts = selection
    ? [["复制", "copy"], ["拆词", 19], ["翻译", 1], ["退出划词", "exit"]]
    : [["划词", 0], ["翻译", 1], ["标注", 2]];
  rail.replaceChildren(...[...shortcuts, ["关闭贴图", 18]].map(([label, action]) => {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = action === 18 ? "× " + label : label;
    if (action === 18) button.setAttribute("aria-label", label);
    button.onclick = () => {
      if (action === "exit") {
        $("pin-text-demo").hidden = true;
        renderPinRail();
        say("已退出划词");
      } else if (action === "copy") {
        say("已模拟复制选中文字");
      } else {
        act(action);
      }
    };
    return button;
  }));
}
function pinTextDemo(split = false) {
  const section = $("pin-text-demo");
  const label = "Lakeside walk and Forest trail";
  const splitRow = pages.pin.actions.findIndex(([, , , action]) => action === "pinSplit");
  section.hidden = false;
  renderPinRail(true);
  if (!split) {
    section.innerHTML = '<p><mark>' + label + '</mark></p>';
    return;
  }

  section.innerHTML = '<div class="pin-panel-heading"><strong>拆词</strong><button type="button" data-close-split aria-label="关闭拆词面板">× 关闭</button></div>' +
    '<label>拆分粒度 <select><option>按词</option><option>按字</option></select></label>' +
    '<div class="pin-tokens" style="display:flex;gap:4px;flex-wrap:wrap;margin-block:8px"></div>' +
    '<output aria-live="polite">点选要保留的字词</output> <button type="button" data-copy-split disabled>复制</button>';
  const group = section.querySelector(".pin-tokens");
  const output = section.querySelector("output");
  const copy = section.querySelector("[data-copy-split]");
  section.querySelector("[data-close-split]").onclick = () => {
    pinTextDemo();
    explain("pin", splitRow);
    say("已关闭拆词面板，保留贴图与原选区");
  };
  const picker = section.querySelector("select");
  let result = "";
  const render = () => {
    const byCharacter = picker.selectedIndex === 1;
    const items = [...label.matchAll(byCharacter ? /\S/gu : /\S+/gu)];
    group.replaceChildren(...items.map((item, i) => {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = item[0];
      button.setAttribute("aria-pressed", "false");
      button.onclick = () => {
        const active = button.getAttribute("aria-pressed") === "true";
        button.setAttribute("aria-pressed", String(!active));
        button.style.background = active ? "" : "#1759a6";
        button.style.color = active ? "" : "white";
        const selected = items.filter((_, n) => group.children[n].getAttribute("aria-pressed") === "true");
        result = selected.reduce((text, match, n) => {
          const previous = selected[n - 1];
          const gap = previous ? label.slice(previous.index + previous[0].length, match.index) : "";
          return text + (/\s/.test(gap) ? " " : "") + match[0];
        }, "");
        output.textContent = result || "点选要保留的字词";
        copy.disabled = !result;
      };
      return button;
    }));
    result = "";
    output.textContent = "点选要保留的字词";
    copy.disabled = true;
  };
  picker.onchange = render;
  copy.onclick = () => {
    say("示例复制结果 · " + result);
    pinTextDemo();
  };
  render();
}

function dragPin() {
  const el = $("art"), stage = $("pin-stage");
  let drag;
  let offset = { x: 0, y: 0 };
  const getGeometry = () => {
    const rect = el.getBoundingClientRect();
    const scale = parseInt(val(9, "100"), 10);
    return {
      angle: Number(val(11, 0)) * Math.PI / 180,
      scale,
      halfWidth: el.offsetWidth * scale / 200,
      halfHeight: el.offsetHeight * scale / 200,
      cx: rect.left + rect.width / 2,
      cy: rect.top + rect.height / 2,
    };
  };
  const rotate = (p, angle) => ({
    x: p.x * Math.cos(angle) - p.y * Math.sin(angle),
    y: p.x * Math.sin(angle) + p.y * Math.cos(angle),
  });
  const direction = (event, g) => {
    if (val(14) === "折叠") return { x: 0, y: 0, action: "move" };
    const p = rotate({ x: event.clientX - g.cx, y: event.clientY - g.cy }, -g.angle);
    const dx = g.halfWidth - Math.abs(p.x), dy = g.halfHeight - Math.abs(p.y);
    if (dx < 0 || dy < 0) {
      return { action: Math.abs(dx) <= 17 && Math.abs(dy) <= 17 ? "rotate" : "none" };
    }
    const edge = Math.min(14, g.halfWidth / 2, g.halfHeight / 2);
    const x = dx <= edge ? Math.sign(p.x) : 0;
    const y = dy <= edge ? Math.sign(p.y) : 0;
    return { x, y, action: x || y ? "resize" : "move" };
  };
  const positions = ["ew-resize", "nwse-resize", "ns-resize", "nesw-resize"];
  const cursorArt = document.createElement("canvas");
  cursorArt.width = cursorArt.height = 24;
  const ctx = cursorArt.getContext("2d");
  ctx.lineCap = ctx.lineJoin = "round";
  ctx.beginPath();
  ctx.arc(12, 12, 7, -Math.PI / 2, Math.PI * 1.15);
  ctx.moveTo(4.5, 10.5);
  ctx.lineTo(6, 15.2);
  ctx.lineTo(11, 13.7);
  ctx.strokeStyle = "white";
  ctx.lineWidth = 4;
  ctx.stroke();
  ctx.strokeStyle = "black";
  ctx.lineWidth = 2;
  ctx.stroke();
  const rotateCursor = 'url("' + cursorArt.toDataURL() + '") 12 12, grab';
  const cursorFor = ({ x, y, action }, g) => {
    if (action === "rotate") return rotateCursor;
    if (action === "none") return "default";
    if (action === "move") return "move";
    const octant = Math.round((Math.atan2(y, x) + g.angle) / (Math.PI / 4));
    return positions[(octant % 4 + 4) % 4];
  };
  const pointerStyle = (cursor) => {
    stage.style.cursor = cursor;
    el.style.cursor = cursor;
  };
  el.tabIndex = 0;
  pointerStyle("default");
  el.onkeydown = (event) => {
    if (event.key.toLowerCase() === "r" && !event.metaKey && !event.ctrlKey && !event.altKey) {
      event.preventDefault();
      act(11);
    }
  };
  stage.onpointerdown = (event) => {
    if (event.button !== 0) return;
    const g = getGeometry();
    const edge = direction(event, g);
    if (edge.action === "none") return;
    stage.setPointerCapture(event.pointerId);
    drag = { ...g, edge, offset, x: event.clientX, y: event.clientY };
  };
  stage.onpointermove = (event) => {
    if (!drag) {
      const g = getGeometry();
      pointerStyle(cursorFor(direction(event, g), g));
      return;
    }
    const { x, y, action } = drag.edge;
    const delta = { x: event.clientX - drag.x, y: event.clientY - drag.y };
    if (action === "rotate") {
      const start = Math.atan2(drag.y - drag.cy, drag.x - drag.cx);
      const end = Math.atan2(event.clientY - drag.cy, event.clientX - drag.cx);
      state.pin11 = (Math.round((drag.angle + end - start) * 180 / Math.PI) % 360 + 360) % 360;
      decorate();
    } else if (action === "resize") {
      const local = rotate(delta, -drag.angle);
      const vx = x * drag.halfWidth * 2, vy = y * drag.halfHeight * 2;
      const projected = 1 + (local.x * vx + local.y * vy) / (vx * vx + vy * vy);
      const percent = Math.min(800, Math.max(10, Math.round(drag.scale * projected)));
      const growth = percent / drag.scale - 1;
      const shift = rotate({ x: x * drag.halfWidth * growth, y: y * drag.halfHeight * growth }, drag.angle);
      state.pin9 = percent + "%";
      offset = { x: drag.offset.x + shift.x, y: drag.offset.y + shift.y };
      decorate();
    } else {
      offset = { x: drag.offset.x + delta.x, y: drag.offset.y + delta.y };
    }
    el.style.translate = offset.x + "px " + offset.y + "px";
  };
  stage.onpointerup = stage.onpointercancel = (event) => {
    const action = drag?.edge.action;
    drag = null;
    const g = getGeometry();
    pointerStyle(cursorFor(direction(event, g), g));
    if (action === "resize" || action === "rotate") {
      controls();
      say(action === "resize" ? "贴图缩放到 " + val(9) : "贴图旋转到 " + val(11) + "°");
    }
  };
}
function decorate() {
  if (id === "pin") {
    let e = $("art");
    e.style.transform =
      "scale(" +
      (val(14) === "折叠" ? 0.25 : parseInt(val(9, "100")) / 100) +
      ") rotate(" +
      val(11, 0) +
      "deg) scaleX(" +
      (val(12) === "开启" ? -1 : 1) +
      ") scaleY(" +
      (val(13) === "开启" ? -1 : 1) +
      ")";
    e.style.opacity = val(10, "100%");
    e.style.boxShadow = val(15) === "开启" ? "0 4px 12px #0005" : "";
    e.style.outline = val(16) === "开启" ? "3px solid #259dfa" : "";
  }
  if (id === "beauty") {
    let f = $("frame"),
      a = $("art"),
      w = $("water"),
      pos = val(7, "右下");
    f.style.background =
      {
        森系雾绿: "#87b8a7",
        暮色暖桃: "#f6b498",
        暗夜曜石: "#26343a",
        极简云白: "white",
        静谧海盐: "#8ebbd9",
        微光蓝灰: "#c4d4db",
        焦糖琥珀: "#ecac55",
      }[val(0)] || "transparent";
    f.style.padding = val(3, 15) + "px";
    f.style.aspectRatio = val(2).replace(":", "/");
    a.style.borderRadius = val(4, 4) + "px";
    a.style.boxShadow = val(5) === "开启" ? "0 8px 20px #0004" : "";
    a.style.border =
      val(1) === "玻璃描边"
        ? "6px solid #fff8"
        : val(1) === "macOS 窗口"
          ? "solid #ddd"
          : "";
    a.style.borderTopWidth = val(1) === "macOS 窗口" ? "22px" : "";
    w.style.inset =
      pos === "平铺"
        ? "10%"
        : pos === "居中"
          ? "45% 0 auto"
          : (pos.includes("上") ? "10% " : "auto ") +
            (pos.includes("右") ? "8% " : "auto ") +
            (pos.includes("下") ? "10% " : "auto ") +
            (pos.includes("左") ? "8%" : "auto");
    w.style.opacity = val(8, "80%");
    w.textContent = ["", "无水印"].includes(val(6))
      ? ""
      : (
          (val(6) === "图片" ? "◈" : $("signature").value || "PeekatShot") +
          "　"
        ).repeat(pos === "平铺" ? 20 : 1);
  }
  if (id === "collage")
    html(
      "tiles",
      `<div style="display:flex;align-items:center;justify-content:center;flex-direction:${state.dir || "row"};gap:${val(2, 5)}px;background:${val(3) === "黑色" ? "black" : val(3) === "白色" ? "white" : "transparent"}">${Array.from({ length: count }, (_, i) => '<img alt="示例截图" src="images/' + (i % 2 ? "annotate" : "region") + '.webp">').join("")}</div>`,
    );
  if (id === "translation")
    $("queue").textContent = slots.join(" → ") || "仅本地翻译";
  if (id === "scroll") {
    $("scroll-grip").textContent = state.scrollReady ? "✓　长图已就绪" : "✥　滚动长截图";
    $("scroll-stage").style.background = state.scrollReady ? "#e0ebe9" : "#a6b5b2";
    $("scroll-auto").textContent = state.scrollReady ? "继续滚动" : "自动滚动";
    $("scroll-manual").textContent = frames > 1 ? "手动续接" : "手动滚动";
    $("frames").textContent =
      "已拼 " +
      frames +
      " 帧　" +
      (val(6) === "接缝"
        ? "检查第 " + Math.max(1, frames - 1) + " 处接缝"
        : "全图预览　" + "▰ ".repeat(Math.min(6, frames)));
  }
}
function startTimer() {
  clearInterval(timer);
  timer = setInterval(() => {
    seconds++;
    $("clock").textContent =
      "● " +
      [Math.floor(seconds / 60), seconds % 60]
        .map((n) => String(n).padStart(2, "0"))
        .join(":");
  }, 1000);
}
function act(i) {
  let k = id,
    [name, how, , d] = panel().actions[i],
    key = k + i;
  index = i;
  explain(k, i);
  say(how);
  if (d[0] === ">") {
    if (k === "rules" && i === 15) {
      for (let n = 2; n <= 12; n++) state["rules" + n] = state["saved" + n];
    }
    if (k === "rules" && i === 13)
      for (let n = 2; n <= 12; n++) state["saved" + n] = val(n);
    if (k === "size" && i === 1) {
      let w = +$("w").value,
        h = +$("h").value;
      if (w < 1 || h < 1) {
        say("宽高需要为正数");
        return;
      }
      let scale = Math.min(1, 900 / w, 450 / h);
      state.rect = [0, 0, w * scale, h * scale];
    }
    if (k === "rules" && d === ">prefs") state.configured = true;

    go(d.slice(1));
    explain(k, i);
    say(name + " → " + panel().name);
    return;
  }
  if (d[0] === "=") say(d.slice(1));
  else
    switch (d) {
      case "pinSelect":
        pinTextDemo();
        break;
      case "pinSplit":
        pinTextDemo(true);
        break;
      case "pinRotate":
        state.pin11 = (Number(val(11, 0)) + 90) % 360;
        break;
      case "exportControl": {
        const target = $("export-" + i);
        const options = $("export-options");
        options.open = i === 8 ? !options.open : true;
        if (!target.closest("p")?.hidden) target.focus();
        break;
      }
      case "shape":
        tool = lastShape;
        break;
      case "draw":
        tool = isAnnotationPage() ? i + 1 : i;
        break;
      case "undo":
        if (marks.length) redo.push(marks.pop());
        else say("暂无可撤销标注");
        paint();
        break;
      case "redo":
        if (redo.length) marks.push(redo.pop());
        else say("暂无可重做标注");
        paint();
        break;
      case "mask":
        if (k === "capture" && !state.configured) {
          go("rules");
          say("首次使用 · 选好规则后点击「保存并立即打码」");
          return;
        }
        state.configured = true;
        if (id === "rules") {
          for (let n = 2; n <= 12; n++) state["saved" + n] = val(n);
          go("capture", pages.capture.actions.findIndex(([, , , action]) => action === "mask"));
        }
        if (state.rules5 === "停用") {
          say("示例邮箱检测已关闭 · 请手动补框");
          return;
        }
        marks.push({ t: 5, s: 0, x: 457, y: 369, u: 688, v: 409, w: 6 });
        redo = [];
        paint();
        say("示例命中邮箱 1 处 · 请人工复核，未执行真实扫描");
        break;
      case "finish":
      case "cancel":
        redo = [];
        if (d === "cancel" && Array.isArray(original)) marks = original.slice();
        go(state.from || "pin");
        return;
      case "all":
      case "resetRules":
        rules(d === "all");
        break;
      case "movePanel":
        $("scroll-panel").style.left = $("scroll-panel").style.left ? "" : "8px";
        break;
      case "auto":
        clearInterval(timer);
        state.scrollReady = false;
        const end = frames + 5;
        timer = setInterval(() => {
          frames++;
          if (frames >= end) {
            clearInterval(timer);
            state.scrollReady = true;
            say("长图已就绪，可编辑、保存、复制或继续滚动。");
          }
          decorate();
        }, 300);
        break;
      case "frame":
        clearInterval(timer);
        state.scrollReady = false;
        frames++;
        break;
      case "pause":
        clearInterval(timer);
        break;
      case "toggle":
        if (timer) {
          clearInterval(timer);
          timer = null;
          say("已暂停");
        } else {
          startTimer();
          say("继续录制示例");
        }
        break;
      case "stop":
        clearInterval(timer);
        timer = null;
        say(seconds ? name + " · 演示结束，未生成文件" : "时间过短");
        break;
      case "find":
        html(
          "findbox",
          '<input id="find" placeholder="查找文字"><input id="replacement" placeholder="替换为">',
        );
        break;
      case "replace":
        if ($("find")?.value) {
          let a = $("find").value;
          say("替换 " + ($("text").value.split(a).length - 1) + " 处");
          draft = $("text").value = $("text").value.replaceAll(
            a,
            () => $("replacement").value,
          );
        } else {
          act(3);
          say("请先输入查找内容");
          return;
        }
        break;
      case "clean":
        if (k === "ocr")
          draft = $("text").value = $("text").value.replace(/\n{2,}/g, "\n");
        else
          $("translation").textContent = $("translation").textContent.replace(
            /\n+/g,
            " ",
          );
        break;
      case "retry":
        draft = $("text").value = raw;
        break;
      case "clear":
        $("reply").textContent = "新会话";
        $("question").value = "";
        break;
      case "ask":
        $("reply").textContent =
          ($("question").value || "解读截图") +
          "\n示例回答 · 上午湖边散步，下午走森林小径。未请求模型。";
        $("question").value = "";
        break;
      case "dateFilter":
      case "appFilter":
      case "favoritesOnly":
      case "favorite":
      case "resetFilters": {
        const f = demoFilters[id], stars = demoStars[id];
        const item = picked;
        if (d === "favorite") {
          if (item < 0) return say("请先选择一张截图");
          if (!stars.delete(item)) stars.add(item);
        } else if (d === "resetFilters") {
          demoFilters[id] = {};
          $("history-query").value = "";
        } else if (d === "favoritesOnly") f[d] = !f[d];
        else f[d] = ((f[d] || 0) + 1) % (d === "dateFilter" ? demoDates : demoApps).length;
        filterHistory();
        break;
      }
      case "remove":
        state["removed" + picked] = true;
        filterHistory();
        break;
      case "confirm":
        html(
          "content",
          '<h3>清空示例历史？</h3><p>包括筛选隐藏的示例截图。</p>' +
          '<button onclick="clearDemoHistory(false)">清空未收藏（保留收藏）</button>' +
          ([0, 1].some(i => !state["removed" + i] && demoStars.history.has(i))
            ? '<button onclick="clearDemoHistory(true)">清空全部（含收藏）</button>' : ""),
        );
        $("modal").showModal();
        break;
      case "add":
        count = Math.min(64, count + 1);
        break;
      case "drop":
        count = Math.max(1, count - 1);
        break;
      case "key":
        say("按组合键 · Backspace 清除，Esc 取消");
        document.onkeydown = (e) => {
          if (e.defaultPrevented || e.isComposing || $("modal").open) return;
          if (["Meta", "Shift", "Control", "Alt"].includes(e.key)) return;
          e.preventDefault();
          if (id === "keys" && e.key !== "Escape") {
            if (e.key === "Backspace") delete state[key];
            else if (
              e.metaKey ||
              e.ctrlKey ||
              e.altKey ||
              e.shiftKey ||
              /^F([1-9]|1[0-9])$/.test(e.key)
            )
              state[key] =
                (e.metaKey ? "⌘" : "") +
                (e.altKey ? "⌥" : "") +
                (e.ctrlKey ? "⌃" : "") +
                (e.shiftKey ? "⇧" : "") +
                (/^Digit[0-9]$/.test(e.code) ? e.code.slice(-1) : e.key.toUpperCase());
            else say("普通键需搭配修饰键");
            controls();
          } else {
            say("已取消快捷键录制");
          }
          document.onkeydown = null;
        };
        break;
      case "clearKeys":
        for (let j = 0; j < pages.keys.actions.length - 1; j++) delete state["keys" + j];
        break;
      case "prev":
      case "next":
        step = Math.max(0, Math.min(3, step + (d === "next" ? 1 : -1)));
        scene();
        break;
      case "slot":
        if (slots.length < 3) slots.push("模型 " + (slots.length + 1));
        else say("最多 3 项");
        break;
      case "up":
        if (slots.length) slots.unshift(slots.pop());
        break;
      case "down":
        if (slots.length) slots.push(slots.shift());
        break;
      case "del":
        slots.pop();
        break;
      default: {
        let opts = d.split(",");
        state[key] = opts[(opts.indexOf(val(i)) + 1) % opts.length];
        say(name + " · " + val(i));
        if (id === "region" && i === 1) {
          state.rect =
            val(i) === "细选"
              ? [452, 360, 705, 414]
              : val(i) === "整屏"
                ? [1, 1, 899, 449]
                : [425, 25, 875, 427];
          paint();
        }
        if (id === "size") ratio("w");
        if (id === "table") table(val(i));
        if (id === "collage" && i < 2) state.dir = i ? "row" : "column";
        if (
          (id === "ocr" && i === 0) ||
          (id === "translate" && i === 1) ||
          (id === "ai" && i === 0)
        )
          scene();
        if (id === "ocr" && i === 2)
          $("text").value =
            val(i) === "智能分段" ? $("text").value.replace(/\n/g, " ") : raw;
      }
    }
  decorate();
  controls();
}
go("capture");
