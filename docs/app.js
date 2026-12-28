"use strict";

const tabs = [...document.querySelectorAll('[role="tab"]')];
function selectTab(tab) {
  for (const item of tabs) {
    const selected = item === tab;
    item.setAttribute("aria-selected", String(selected));
    item.tabIndex = selected ? 0 : -1;
    document.getElementById(item.getAttribute("aria-controls")).hidden =
      !selected;
  }
}
tabs.forEach((tab, index) => {
  tab.addEventListener("click", () => selectTab(tab));
  tab.addEventListener("keydown", (event) => {
    let next;
    if (event.key === "ArrowDown" || event.key === "ArrowRight")
      next = (index + 1) % tabs.length;
    if (event.key === "ArrowUp" || event.key === "ArrowLeft")
      next = (index - 1 + tabs.length) % tabs.length;
    if (event.key === "Home") next = 0;
    if (event.key === "End") next = tabs.length - 1;
    if (next === undefined) return;
    event.preventDefault();
    selectTab(tabs[next]);
    tabs[next].focus();
  });
});

document.querySelectorAll("[data-module]").forEach((input) => {
  input.addEventListener("change", () => {
    document.querySelector(`[data-preview="${input.dataset.module}"]`).hidden =
      !input.checked;
    const preview = document.querySelector(".demo-menubar");
    const empty = [...preview.children].every((item) => item.hidden);
    preview.classList.toggle("empty", empty);
    preview.setAttribute(
      "aria-label",
      empty ? "菜单栏示例：仅显示 App 图标" : "菜单栏组件示例",
    );
  });
});

document.querySelectorAll(".window-card").forEach((button) => {
  button.addEventListener("click", () => {
    document.getElementById("window-selection").textContent = button.dataset.windowTitle;
    document.querySelectorAll(".window-card").forEach((item) => {
      item.classList.toggle("selected", item === button);
      item.setAttribute("aria-pressed", String(item === button));
    });
  });
});

document.getElementById("copy-command").addEventListener("click", async () => {
  const status = document.getElementById("copy-status");
  try {
    await navigator.clipboard.writeText(
      document.getElementById("build-command").textContent,
    );
    status.textContent = "构建命令已复制。";
  } catch {
    status.textContent = "无法访问剪贴板，请选择并复制上面的命令。";
  }
});

// Stable Releases links remain usable if GitHub is unavailable or rate limited.
async function loadLatestRelease() {
  try {
    const response = await fetch(
      "https://api.github.com/repos/Unagi-cq/EasyMacTools/releases/latest",
      { signal: AbortSignal.timeout(6000) },
    );
    if (!response.ok) return;
    const release = await response.json();
    if (!/^v\d+\.\d+\.\d+$/.test(release.tag_name)) return;
    document.querySelectorAll(".release-version").forEach((item) => {
      item.textContent = release.tag_name;
    });
    document.querySelectorAll("[data-download]").forEach((link) => {
      const asset = (release.assets || []).find(
        (item) =>
          item.name ===
          `EasyMacTools-${release.tag_name}-${link.dataset.download}.dmg`,
      );
      if (
        asset &&
        asset.browser_download_url?.startsWith(
          "https://github.com/Unagi-cq/EasyMacTools/releases/download/",
        )
      ) {
        link.href = asset.browser_download_url;
      }
    });
  } catch {
    /* Keep the permanent Releases fallback. */
  }
}
loadLatestRelease();
