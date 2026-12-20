# without -r, make's built-in %: %.sh rule would turn any stray target name into a copied script
MAKEFLAGS += -r

# install root; everything Basalt needs at run time lives under it, so deleting it removes the install
DIST ?= dist
# uv's Python and cache stay inside DIST so deleting it removes everything
UV_PYTHON_DIR ?= $(DIST)/uv-python
UV_CACHE ?= $(DIST)/uv-cache
# host-side bind address; anything but loopback requires BASALT_API_KEY
BIND_ADDR ?= 127.0.0.1
# fixed path so make stop can remove the key file when the serve shell was killed before its trap ran
KEY_FILE := $(DIST)/api-key

# pinned so every install runs one fixed engine; v0.10.0 has a tag but no published release
BASALT_VERSION := v0.9.0
BASALT_URL := https://github.com/jesdga95/basalt/releases/download/$(BASALT_VERSION)/basalt-$(BASALT_VERSION)-windows-x64.zip
BASALT_SIZE := 96839802
BASALT_SHA256 := 7fef245fec8d8a5e75df2b5723fc55007305eed248485e1001aec667b23b5685
BASALT_ZIP := downloads/basalt-$(BASALT_VERSION)/basalt-$(BASALT_VERSION)-windows-x64.zip
BASALT_DIR := $(DIST)/basalt-$(BASALT_VERSION)
BIN_DIR := $(BASALT_DIR)/bin
BIN := $(BIN_DIR)/basalt.exe

# not bundled with Basalt; version, size and hash from the libcublas windows-x86_64 entry of
# https://developer.download.nvidia.com/compute/cuda/redist/redistrib_13.0.2.json (Basalt's CUDA build)
CUBLAS_VERSION := 13.1.0.3
CUBLAS_URL := https://developer.download.nvidia.com/compute/cuda/redist/libcublas/windows-x86_64/libcublas-windows-x86_64-$(CUBLAS_VERSION)-archive.zip
CUBLAS_SIZE := 403672823
CUBLAS_SHA256 := 4ac4847bbe4f7709b244956fcfc32197a2954ee70b155cb67eebd9ee26f7e339
CUBLAS_ZIP := downloads/cublas-$(CUBLAS_VERSION)/libcublas-windows-x86_64-$(CUBLAS_VERSION)-archive.zip

# not bundled with Basalt, which loads FFmpeg 6-9 shared libraries at run time for video input;
# Gyan's versioned release tag, size and sha from the GitHub release API (matches the winget manifest);
# the shared build because the static one ships no DLLs
FFMPEG_VERSION := 9.1
FFMPEG_URL := https://github.com/GyanD/codexffmpeg/releases/download/$(FFMPEG_VERSION)/ffmpeg-$(FFMPEG_VERSION)-full_build-shared.zip
FFMPEG_SIZE := 104990867
FFMPEG_SHA256 := d010a19b78d5eae62dca8d4c7f195acd56dae8ed6fb85f72821edd9437da2898
FFMPEG_ZIP := downloads/ffmpeg-$(FFMPEG_VERSION)/ffmpeg-$(FFMPEG_VERSION)-full_build-shared.zip
# the libraries Basalt loads; their presence marks FFmpeg as installed
FFMPEG_LIBS := avformat-63 avcodec-63 avutil-61 swscale-10

# only used when uv is not on PATH; sha from the release's published uv-x86_64-pc-windows-msvc.zip.sha256
UV_VERSION := 0.14.0
UV_URL := https://github.com/astral-sh/uv/releases/download/$(UV_VERSION)/uv-x86_64-pc-windows-msvc.zip
UV_SIZE := 15809813
UV_SHA256 := 4599e5fcab7f4eb1c1524c2ead0a95f825971b5d32015cdc22477193b4b7e27f
UV_ZIP := downloads/uv-$(UV_VERSION)/uv-x86_64-pc-windows-msvc.zip

# uv picks CPython 3.15 on a fresh machine, where pyyaml has no wheel (basalt issue 3320)
PYTHON_VERSION := 3.14

# official pack from the engine author at one revision; the n-gram table and both drafters are inside the file
MODEL_REPO := jesdga/Qwen4-35B-A3B-Basalt
MODEL_FILE := Qwen4-35B-A3B-NVFP4.basalt
MODEL_REV := e986e975935d96b01f491dd9f9bf4ca9dce112d5
MODEL_URL := https://huggingface.co/$(MODEL_REPO)/resolve/$(MODEL_REV)/$(MODEL_FILE)
MODEL_SHA256 := 09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0
# byte size of the pinned revision; lets model skip hashing
MODEL_SIZE := 34384266513
# versioned name: upstream reuses the same file name across revisions, so each revision gets its own local file
MODEL := models/Qwen4-35B-A3B-NVFP4.e986e97.basalt

.PHONY: setup engine model verify serve stop

setup: engine model
	@echo "Setup complete. Next step: make serve"

# $(1) local file, $(2) url, $(3) pinned byte size, $(4) sha256, $(5) size label
define fetch
if test -f "$(1)" && [ "$$(wc -c < "$(1)")" -eq $(3) ]; then \
	echo "$(1) already present."; \
else \
	mkdir -p "$(dir $(1))"; \
	part=0; \
	test -f "$(1).part" && part=$$(wc -c < "$(1).part"); \
	if [ "$$part" -lt $(3) ]; then \
		echo "Downloading $(notdir $(2)) (~$(5), resumable)..."; \
		curl -L --fail --retry 3 -C - -o "$(1).part" "$(2)" || exit 1; \
	fi; \
	if echo "$(4)  $(1).part" | sha256sum --check --status; then \
		mv "$(1).part" "$(1)" && echo "Downloaded and verified $(1)."; \
	else \
		rm -f "$(1).part"; \
		echo "Checksum mismatch; removed $(1).part, the next run downloads afresh."; \
		exit 1; \
	fi; \
fi
endef

# $(1) local file, $(2) sha256; a subshell so its exit does not end the recipe
define check
( test -f "$(1)" || { echo "Missing $(1) - run make model."; exit 1; }; \
if echo "$(2)  $(1)" | sha256sum --check --status; then \
	echo "$(1) checksum OK."; \
else \
	echo "$(1) checksum MISMATCH (expected $(2))."; \
	exit 1; \
fi )
endef

# the extract goes through a temp dir so a failed unzip leaves no half install
engine:
	@$(call fetch,$(BASALT_ZIP),$(BASALT_URL),$(BASALT_SIZE),$(BASALT_SHA256),92 MB)
	@if test -f "$(BIN)"; then \
		echo "$(BASALT_DIR) already extracted."; \
	else \
		rm -rf "$(BASALT_DIR).tmp"; \
		mkdir -p "$(BASALT_DIR).tmp"; \
		unzip -q "$(BASALT_ZIP)" -d "$(BASALT_DIR).tmp" || exit 1; \
		mv "$(BASALT_DIR).tmp"/*/ "$(BASALT_DIR)" && rmdir "$(BASALT_DIR).tmp" || exit 1; \
	fi
	@if test -f "$(BIN_DIR)/cublas64_13.dll" && test -f "$(BIN_DIR)/cublasLt64_13.dll"; then \
		echo "cuBLAS DLLs already beside basalt.exe."; \
	else \
		$(call fetch,$(CUBLAS_ZIP),$(CUBLAS_URL),$(CUBLAS_SIZE),$(CUBLAS_SHA256),385 MB); \
		unzip -q -j -o "$(CUBLAS_ZIP)" '*/bin/x64/cublas64_13.dll' '*/bin/x64/cublasLt64_13.dll' -d "$(BIN_DIR)" || exit 1; \
	fi
	@have=1; \
	for lib in $(FFMPEG_LIBS); do test -f "$(BIN_DIR)/$$lib.dll" || have=0; done; \
	if [ "$$have" -eq 1 ]; then \
		echo "FFmpeg DLLs already beside basalt.exe."; \
	else \
		$(call fetch,$(FFMPEG_ZIP),$(FFMPEG_URL),$(FFMPEG_SIZE),$(FFMPEG_SHA256),100 MB); \
		rm -rf "$(DIST)/ffmpeg.tmp"; \
		mkdir -p "$(DIST)/ffmpeg.tmp"; \
		unzip -q -j "$(FFMPEG_ZIP)" '*/bin/*.dll' -d "$(DIST)/ffmpeg.tmp" || exit 1; \
		mv -f "$(DIST)/ffmpeg.tmp"/*.dll "$(BIN_DIR)/" && rmdir "$(DIST)/ffmpeg.tmp" || exit 1; \
	fi
	@if command -v uv >/dev/null 2>&1; then \
		uv=uv; \
	else \
		$(call fetch,$(UV_ZIP),$(UV_URL),$(UV_SIZE),$(UV_SHA256),15 MB); \
		test -f "$(DIST)/uv-$(UV_VERSION)/uv.exe" || { mkdir -p "$(DIST)/uv-$(UV_VERSION)" && unzip -q -o "$(UV_ZIP)" -d "$(DIST)/uv-$(UV_VERSION)"; } || exit 1; \
		uv="$$(cd "$(DIST)/uv-$(UV_VERSION)" && pwd)/uv.exe"; \
	fi; \
	mkdir -p "$(UV_PYTHON_DIR)" "$(UV_CACHE)"; \
	UV_PYTHON_INSTALL_DIR=$$(cygpath -aw "$(UV_PYTHON_DIR)"); \
	UV_CACHE_DIR=$$(cygpath -aw "$(UV_CACHE)"); \
	export UV_PYTHON_INSTALL_DIR UV_CACHE_DIR; \
	( cd "$(BASALT_DIR)" && "$$uv" sync --python $(PYTHON_VERSION) ) || exit 1
# jq is not in Git for Windows; fails only on engine checks, model and config checks belong to serve
	@out=$$("$(BIN)" doctor --json || true); \
	rc=0; \
	printf '%s\n' "$$out" | powershell.exe -NoProfile -Command '$$j = $$null; try { $$j = [Console]::In.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop } catch {}; foreach ($$c in $$j.checks) { "{0}  {1}  {2}" -f $$c.status, $$c.id, $$c.message }; $$bad = 0; foreach ($$id in "driver","gpu","cublas","python") { $$c = @($$j.checks | Where-Object { $$_.id -eq $$id }); if ($$c.Count -eq 0 -or $$c[0].status -eq "fail") { $$bad++ } }; exit $$bad' || rc=$$?; \
	if [ "$$rc" -ne 0 ]; then \
		echo "doctor reports $$rc failing or missing engine check(s)."; \
		echo "No output at all usually means the VC++ v14 Redistributable x64 is missing."; \
		exit 1; \
	fi; \
	echo "Basalt engine installed: $(BIN)"

model:
	@$(call fetch,$(MODEL),$(MODEL_URL),$(MODEL_SIZE),$(MODEL_SHA256),32 GiB)

verify:
	@rc=0; \
	$(call check,$(MODEL),$(MODEL_SHA256)) || rc=1; \
	exit $$rc

# PIDs of basalt processes and of python.exe under DIST (the server child), one per line;
# every $ is doubled once for make, and the PowerShell stays on one line so sh keeps it whole
define basalt_fns
basalt_pids() { \
	BASALT_DIST_W=$$(cygpath -aw "$(DIST)") powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '$$d = $$env:BASALT_DIST_W.TrimEnd("\") + "\"; Get-CimInstance Win32_Process | Where-Object { $$_.Name -match "^(basalt.*|pythonw?)\.exe$$" -and (($$_.ExecutablePath -and $$_.ExecutablePath.StartsWith($$d, [StringComparison]::OrdinalIgnoreCase)) -or ($$_.CommandLine -and $$_.CommandLine.IndexOf($$d, [StringComparison]::OrdinalIgnoreCase) -ge 0)) } | ForEach-Object { $$_.ProcessId }' | tr -d '\r'; \
}; \
stop_basalt() { \
	rm -f "$(KEY_FILE)"; \
	pids=$$(basalt_pids); \
	if [ -z "$$pids" ]; then \
		echo "Basalt is not running."; \
		return 0; \
	fi; \
	for pid in $$pids; do \
		MSYS_NO_PATHCONV=1 taskkill /PID "$$pid" /T /F >/dev/null 2>&1 || true; \
	done; \
	n=0; \
	while [ -n "$$(basalt_pids)" ] && [ $$n -lt 30 ]; do \
		sleep 1; \
		n=$$((n + 1)); \
	done; \
	if [ -n "$$(basalt_pids)" ]; then \
		echo "Basalt processes survived: $$(basalt_pids | tr '\n' ' ')"; \
		return 1; \
	fi; \
	echo "Stopped Basalt."; \
}
endef

serve:
# same make-time test as the --api-key-file emission below, so the guard and the flags cannot disagree
	@if [ "$(BIND_ADDR)" != 127.0.0.1 ] && [ -z "$(if $(BASALT_API_KEY),set)" ]; then \
		echo "BIND_ADDR=$(BIND_ADDR) exposes the server beyond loopback; set BASALT_API_KEY first."; \
		exit 1; \
	fi
	@test -f "$(BIN)" || { echo "Missing $(BIN) - run make setup."; exit 1; }
	@test -f "$(MODEL)" || { echo "Missing $(MODEL) - run make model."; exit 1; }
# the key goes through a file read from the environment, so it never reaches the Basalt command line or the log
# host trap is only a fallback (native Windows make may kill this shell first); make stop clears the processes and the key file
	@$(basalt_fns); \
	if [ -n "$$(basalt_pids)" ]; then \
		echo "Basalt is already running; stop it first: make stop"; \
		exit 1; \
	fi; \
	set --; \
	$(if $(BASALT_API_KEY),mkdir -p "$(DIST)"; ( umask 077; printf '%s\n' "$$BASALT_API_KEY" > "$(KEY_FILE)" ); set -- --api-key-file "$$(cygpath -aw "$(KEY_FILE)")";) \
	mkdir -p logs; \
	set -o pipefail; \
	trap 'trap - EXIT; stop_basalt' EXIT; \
	trap 'exit 130' INT TERM; \
	export PYTHONUNBUFFERED=1; \
	"$(BIN)" serve "$$(cygpath -w "$(MODEL)")" \
		--alias qwen4-35b-a3b-nvfp4 \
		--gpu 0 \
		--vision dynamic \
		--vram-reserve-mib 700 \
		--max-context 262144 \
		--kv int8 \
		--ple-io ram \
		--max-running 4 \
		--conversation-cache-mib 8192 \
		--host $(BIND_ADDR) \
		--port 8080 \
		--health-loading 503 \
		"$$@" 2>&1 | tee -a logs/serve.log & \
	wait $$!

stop:
	@$(basalt_fns); \
	stop_basalt

# Sampling flags are omitted above: the pack carries its own defaults
# (temp=1.0 top_p=0.95 top_k=20 in the [server] start line of logs/serve.log).
# --ple-io ram locks the n-gram table in host RAM for faster long-prompt reads; --ple-io direct reads
# it from the model file instead, for about 10.7 GiB less host RAM and slower long-prompt reads.
# --max-running 4 sets four parallel slots; starting them took 0.18 GiB of VRAM, but their KV grows
# from the pool the expert cache shares, so long conversations side by side push experts out of VRAM.
# Four slots also raised the engine's working set to 33.5 GiB against 26.9 GiB with one slot.
# --conversation-cache-mib 8192 parks idle conversations in RAM; it fills only as they are parked
# and keeps 2.5 GiB of RAM free.
