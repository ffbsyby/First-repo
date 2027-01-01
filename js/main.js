(function () {
  "use strict";

  const MAX_SIZE = 5 * 1024 * 1024; // 5 MB
  const fileInput = document.getElementById("fileInput");
  const pickBtn = document.getElementById("pickBtn");
  const uploadBox = document.getElementById("uploadBox");
  const uploadList = document.getElementById("uploadList");
  const status = document.getElementById("uploadStatus");

  function formatSize(bytes) {
    if (bytes < 1024) return bytes + " B";
    if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " KB";
    return (bytes / (1024 * 1024)).toFixed(2) + " MB";
  }

  function addEntry(file, ok) {
    const li = document.createElement("li");
    if (!ok) li.classList.add("rejected");
    const name = document.createElement("span");
    name.className = "name";
    name.textContent = file.name;
    const size = document.createElement("span");
    size.className = "size";
    size.textContent = formatSize(file.size) + (ok ? "" : " — 超过限制，已拒绝");
    li.appendChild(name);
    li.appendChild(size);
    uploadList.appendChild(li);
  }

  function handleFiles(files) {
    const arr = Array.from(files);
    if (arr.length === 0) return;
    let accepted = 0;
    let rejected = 0;
    arr.forEach(function (file) {
      if (file.size > MAX_SIZE) {
        addEntry(file, false);
        rejected++;
      } else {
        addEntry(file, true);
        accepted++;
      }
    });
    status.textContent =
      "已选择 " + arr.length + " 个文件：通过 " + accepted + " 个，拒绝 " + rejected + " 个。" +
      (rejected > 0 ? "（超过 5 MB 的文件未被接受）" : "") +
      " 注意：本站无后端，文件不会被保存，仅做演示。";
    status.classList.toggle("error", rejected > 0);
  }

  pickBtn.addEventListener("click", function () { fileInput.click(); });
  fileInput.addEventListener("change", function () {
    handleFiles(fileInput.files);
    fileInput.value = "";
  });

  uploadBox.addEventListener("click", function (e) {
    if (e.target === uploadBox) fileInput.click();
  });
  uploadBox.addEventListener("dragover", function (e) {
    e.preventDefault();
    uploadBox.classList.add("dragover");
  });
  uploadBox.addEventListener("dragleave", function () {
    uploadBox.classList.remove("dragover");
  });
  uploadBox.addEventListener("drop", function (e) {
    e.preventDefault();
    uploadBox.classList.remove("dragover");
    handleFiles(e.dataTransfer.files);
  });
})();
