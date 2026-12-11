#!/usr/bin/env bash
set -euo pipefail

# 初始化默认路径与安装选项
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_JAR_URL="https://github.com/crrashh1542/pure-writer-linux-agent/releases/latest/download/pure-writer-linux-agent.jar"
JAR_URL="${PW_HELPER_JAR_URL:-$DEFAULT_JAR_URL}"
SEVENZIP_URL="${PW_SEVENZIP_JAR_URL:-}"

INSTALL_DIR="/opt/PureWriter2"
EXE_PATH=""
WINDOWS_DIR=""
JDK_ARG=""
AGENT_MODE=""
LOCAL_JAR=""
SEVENZIP_JAR=""
NO_SEVENZIP=false
DESKTOP_SHORTCUT=""
EXTRA_FONTS=()

usage() {
  cat <<EOF
用法: $(basename "$0") [PureWriter-*-Windows-x64.exe 路径] [选项]

解包官方 Windows 版 Pure Writer 2 安装程序，并在 Linux 上部署为原生运行环境。

选项:
  --exe <path>           官方 Windows .exe 安装包路径
  --windows-dir <path>   从已安装好的 Windows Pure Writer 2 目录迁移
  --prefix <dir>         目标安装目录，默认为 /opt/PureWriter2
  --jdk <path>           指定 Linux JDK/JRE 17+ 目录
  --extra-fonts <path>   额外导入的 .ttf/.otf 字体文件或目录，可重复指定
  --download             自动从网络下载 pure-writer-linux-agent.jar，默认启用
  --build                通过 make 在本地手动构建 pure-writer-linux-agent.jar
  --local-jar <path>     使用指定的本地 pure-writer-linux-agent.jar 文件
  --jar-url <url>        覆盖 pure-writer-linux-agent.jar 的默认下载地址
  --sevenzip-jar <path>  使用指定的本地 Linux sevenzipjbinding 平台 JAR
  --sevenzip-url <url>   覆盖 sevenzipjbinding Linux JAR 的下载地址
  --no-sevenzip          跳过安装 Linux 原生 lib7-Zip-JBinding 平台包
  --desktop-shortcut     在桌面创建启动图标（默认）
  --no-desktop-shortcut  跳过在桌面创建启动图标
  -h, --help             显示此帮助信息
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --exe)
      EXE_PATH="${2:?--exe 缺少路径参数}"
      shift 2
      ;;
    --windows-dir)
      WINDOWS_DIR="${2:?--windows-dir 缺少路径参数}"
      shift 2
      ;;
    --prefix)
      INSTALL_DIR="${2:?--prefix 缺少路径参数}"
      shift 2
      ;;
    --jdk)
      JDK_ARG="${2:?--jdk 缺少路径参数}"
      shift 2
      ;;
    --extra-fonts)
      EXTRA_FONTS+=("${2:?--extra-fonts 缺少路径参数}")
      shift 2
      ;;
    --download)
      AGENT_MODE="download"
      shift
      ;;
    --build)
      AGENT_MODE="build"
      shift
      ;;
    --local-jar)
      AGENT_MODE="local"
      LOCAL_JAR="${2:?--local-jar 缺少路径参数}"
      shift 2
      ;;
    --jar-url)
      JAR_URL="${2:?--jar-url 缺少 URL 参数}"
      shift 2
      ;;
    --sevenzip-jar)
      SEVENZIP_JAR="${2:?--sevenzip-jar 缺少路径参数}"
      shift 2
      ;;
    --sevenzip-url)
      SEVENZIP_URL="${2:?--sevenzip-url 缺少 URL 参数}"
      shift 2
      ;;
    --no-sevenzip)
      NO_SEVENZIP=true
      shift
      ;;
    --desktop-shortcut)
      DESKTOP_SHORTCUT="yes"
      shift
      ;;
    --no-desktop-shortcut)
      DESKTOP_SHORTCUT="no"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "未知选项: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -z "$EXE_PATH" ]]; then
        EXE_PATH="$1"
        shift
      else
        echo "多余的位置参数: $1" >&2
        usage >&2
        exit 1
      fi
      ;;
  esac
done

# 若在交互终端中运行且未提供 .exe 或 --windows-dir，则提示用户输入路径
if [[ -z "$EXE_PATH" && -z "$WINDOWS_DIR" ]]; then
  if [[ -t 0 ]]; then
    read -r -p "请输入下载的 Pure Writer 2 Windows 安装包 (.exe) 路径: " EXE_PATH
    # 去除拖放文件到终端时可能带有的首尾引号
    EXE_PATH="${EXE_PATH%\"}"
    EXE_PATH="${EXE_PATH#\"}"
    EXE_PATH="${EXE_PATH%\'}"
    EXE_PATH="${EXE_PATH#\'}"
  else
    echo "错误: 请提供 Windows .exe 安装包路径，或使用 --windows-dir。" >&2
    usage >&2
    exit 1
  fi
fi

if [[ -n "$EXE_PATH" && ! -f "$EXE_PATH" ]]; then
  echo "错误: 找不到安装包文件: $EXE_PATH" >&2
  exit 1
fi

if [[ -n "$WINDOWS_DIR" && ( ! -f "$WINDOWS_DIR/app/app.jar" ) ]]; then
  echo "错误: '$WINDOWS_DIR' 不是有效的 Pure Writer 2 目录！" >&2
  exit 1
fi

# 若未显式指定获取方式，在交互终端下提示用户选择，默认自动从网络下载
if [[ -z "$AGENT_MODE" ]]; then
  if [[ -t 0 ]]; then
    echo "请选择兼容层 pure-writer-linux-agent.jar 获取方式:"
    echo "  [1] 自动从网络下载（默认）"
    echo "  [2] 本地手动构建，需安装 JDK 17+"
    read -r -p "请输入选项 [1/2]: " choice
    case "${choice:-1}" in
      2) AGENT_MODE="build" ;;
      *) AGENT_MODE="download" ;;
    esac
  else
    AGENT_MODE="download"
  fi
fi

# 检查目标安装目录是否具备写入权限
check_writable_target() {
  local target="$1"
  local probe="$target"
  while [[ ! -e "$probe" && "$probe" != "/" ]]; do
    probe="$(dirname "$probe")"
  done
  [[ -w "$probe" ]]
}

if ! check_writable_target "$INSTALL_DIR"; then
  if [[ "$EUID" -ne 0 ]]; then
    echo "错误: 对 '$INSTALL_DIR' 没有写入权限。" >&2
    echo "如需安装到系统目录 /opt/PureWriter2，请使用 sudo 运行:" >&2
    echo "  sudo $0 ${EXE_PATH:+\"$EXE_PATH\"}" >&2
    echo "或通过 --prefix 安装到当前用户目录:" >&2
    echo "  $0 ${EXE_PATH:+\"$EXE_PATH\"} --prefix \"\${XDG_DATA_HOME:-\$HOME/.local/share}/pure-writer-2\"" >&2
    exit 1
  fi
fi

# 校验候选目录是否为支持桌面 AWT 的 Linux JDK/JRE 17+
check_java_runtime() {
  local candidate="$1"
  local java_bin="$candidate/bin/java"
  [[ -x "$java_bin" ]] || return 1
  [[ -f "$candidate/lib/libawt_xawt.so" ]] || return 1
  local ver_str major
  ver_str="$("$java_bin" -version 2>&1 || true)"
  major="$(printf '%s\n' "$ver_str" | sed -nE 's/.*version "([0-9]+).*/\1/p' | head -n 1)"
  [[ -n "$major" && "$major" -ge 17 ]]
}

# 按优先级自动检测可用的 Linux Java 17+ 运行时
detect_java_runtime() {
  if [[ -n "$JDK_ARG" ]]; then
    if check_java_runtime "$JDK_ARG"; then
      printf '%s\n' "$JDK_ARG"
      return 0
    fi
    echo "错误: --jdk '$JDK_ARG' 不是有效的 Linux JDK/JRE 17+，或缺少桌面 AWT 支持。" >&2
    return 1
  fi
  if [[ -n "${JAVA_HOME:-}" ]] && check_java_runtime "$JAVA_HOME"; then
    printf '%s\n' "$JAVA_HOME"
    return 0
  fi
  local dir
  local candidates=()
  if [[ -d /usr/lib/jvm ]]; then
    while IFS= read -r dir; do
      candidates+=("$dir")
    done < <(ls -1dr /usr/lib/jvm/* 2>/dev/null || true)
  fi
  for dir in "${candidates[@]+"${candidates[@]}"}"; do
    [[ -d "$dir" ]] || continue
    if check_java_runtime "$dir"; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
  if command -v java >/dev/null 2>&1; then
    local resolved
    resolved="$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")"
    if check_java_runtime "$resolved"; then
      printf '%s\n' "$resolved"
      return 0
    fi
  fi
  echo "错误: 未找到支持桌面 AWT（libawt_xawt.so）的 Linux JDK/JRE 17+。" >&2
  return 1
}

SYSTEM_JDK="$(detect_java_runtime)"
echo "使用 Linux Java 运行时: $SYSTEM_JDK"

# 退出时自动清理临时解包目录
TMP_WORK=""
cleanup() {
  if [[ -n "$TMP_WORK" && -d "$TMP_WORK" ]]; then
    rm -rf "$TMP_WORK"
  fi
}
trap cleanup EXIT

mkdir -p "$INSTALL_DIR/app" "$INSTALL_DIR/agent" "$INSTALL_DIR/runtime/lib/fonts"

# 1. 从 .exe 安装包解包或从已有 Windows 安装目录复制程序文件
if [[ -n "$EXE_PATH" ]]; then
  SEVENZ=""
  for cmd in 7z 7zz 7za; do
    if command -v "$cmd" >/dev/null 2>&1; then
      SEVENZ="$cmd"
      break
    fi
  done
  if [[ -z "$SEVENZ" ]]; then
    echo "错误: 需要安装 '7z'（7zip / p7zip）才能解包 $EXE_PATH。" >&2
    exit 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "错误: 需要 'python3' 来识别解包后的安装文件。" >&2
    exit 1
  fi

  TMP_WORK="$(mktemp -d)"
  UNPACK_DIR="$TMP_WORK/unpacked"
  mkdir -p "$UNPACK_DIR"
  echo "正在解包 $EXE_PATH ..."
  "$SEVENZ" e -y "$EXE_PATH" -o"$UNPACK_DIR" >/dev/null

  python3 - "$UNPACK_DIR" "$INSTALL_DIR" "$EXE_PATH" <<'PY'
import os
import re
import shutil
import struct
import sys
import zipfile

unpack_dir, install_dir, exe_path = sys.argv[1], sys.argv[2], sys.argv[3]
app_dir = os.path.join(install_dir, "app")
fonts_dir = os.path.join(install_dir, "runtime", "lib", "fonts")
os.makedirs(app_dir, exist_ok=True)
os.makedirs(fonts_dir, exist_ok=True)

# 解析 OpenType/TrueType 字体文件的 name 表，提取 PostScript 名称（ID 6）或完整名称（ID 4）
def read_opentype_name(data):
    if len(data) < 12:
        return None
    num_tables = struct.unpack_from(">H", data, 4)[0]
    for i in range(num_tables):
        off = 12 + i * 16
        if off + 16 > len(data):
            break
        tag = data[off:off+4]
        if tag == b"name":
            tbl_off, tbl_len = struct.unpack_from(">II", data, off + 8)
            if tbl_off + 6 > len(data):
                return None
            count, str_off = struct.unpack_from(">HH", data, tbl_off + 2)
            str_base = tbl_off + str_off
            candidates = {}
            for r in range(count):
                rec_off = tbl_off + 6 + r * 12
                if rec_off + 12 > len(data):
                    break
                pid, eid, lid, nid, length, offset = struct.unpack_from(">HHHHHH", data, rec_off)
                if nid not in (4, 6):
                    continue
                s_start = str_base + offset
                s_end = s_start + length
                if s_end > len(data):
                    continue
                raw = data[s_start:s_end]
                try:
                    if pid in (0, 3):
                        text = raw.decode("utf-16-be", errors="ignore").strip()
                    else:
                        text = raw.decode("latin1", errors="ignore").strip()
                except Exception:
                    continue
                if not text:
                    continue
                score = (1 if nid == 6 else 0, 1 if pid == 3 else 0, 1 if lid == 0x0409 else 0)
                if score not in candidates:
                    candidates[score] = text
            if candidates:
                best = max(candidates.keys())
                return candidates[best]
    return None

found_jar = False
found_cfg = False
found_ico = False
fonts_found = 0

# 按文件头特征识别解包后的 app.jar、.cfg、.ico 与内置字体
for name in sorted(os.listdir(unpack_dir)):
    p = os.path.join(unpack_dir, name)
    if not os.path.isfile(p):
        continue
    sz = os.path.getsize(p)
    with open(p, "rb") as f:
        head = f.read(1024)

    if head[:4] == b"PK\x03\x04":
        try:
            with zipfile.ZipFile(p) as z:
                if "META-INF/MANIFEST.MF" in z.namelist():
                    mf = z.read("META-INF/MANIFEST.MF").decode("utf-8", errors="ignore")
                    if "com.drakeet.writer." in mf:
                        shutil.copy2(p, os.path.join(app_dir, "app.jar"))
                        found_jar = True
                        continue
        except Exception:
            pass
    elif b"[Application]" in head and b"app.mainclass=" in head:
        shutil.copy2(p, os.path.join(app_dir, "Pure Writer 2.cfg"))
        found_cfg = True
        continue
    elif head[:4] == b"\x00\x00\x01\x00" and sz > 1000:
        shutil.copy2(p, os.path.join(install_dir, "Pure Writer 2.ico"))
        found_ico = True
        continue
    elif head[:4] in (b"\x00\x01\x00\x00", b"OTTO") and sz > 50_000:
        with open(p, "rb") as f:
            font_data = f.read()
        ext = ".otf" if head[:4] == b"OTTO" else ".ttf"
        font_name = read_opentype_name(font_data) or f"bundled-font-{fonts_found}"
        safe_name = "".join(c if (c.isalnum() or c in "-_.") else "-" for c in font_name).strip("-")
        if not safe_name:
            safe_name = f"bundled-font-{fonts_found}"
        dst = os.path.join(fonts_dir, safe_name + ext)
        shutil.copy2(p, dst)
        os.chmod(dst, 0o644)
        fonts_found += 1

if not found_jar:
    raise SystemExit("错误: 未能在安装包中找到 Pure Writer 的 app.jar。")

# 若安装包内未包含 .cfg，则尝试从 .exe 文件名动态提取版本号并生成配置
if not found_cfg:
    m = re.search(r"(\d+)\.(\d+)\.(\d+)", os.path.basename(exe_path))
    if m:
        maj, mino, pat = int(m.group(1)), int(m.group(2)), int(m.group(3))
        ver = f"{maj}.{mino}.{pat}"
        code = maj * 1000000 + mino * 10000 + pat * 1000
        cfg_lines = [
            "[Application]",
            "app.classpath=$APPDIR\\app.jar",
            "app.mainclass=com.drakeet.writer.Wwwwwww",
            "",
            "[JavaOptions]",
            f"java-options=-Djpackage.app-version={ver}",
            "java-options=-Dfile.encoding=UTF-8",
            "java-options=-XX:+IgnoreUnrecognizedVMOptions",
            "java-options=-XX:-OmitStackTraceInFastThrow",
            f"java-options=-DnativeVersionName={ver}",
            f"java-options=-DnativeVersionCode={code}",
            "java-options=-Dswing.bufferPerWindow=true",
        ]
        with open(os.path.join(app_dir, "Pure Writer 2.cfg"), "w", encoding="utf-8") as cf:
            cf.write("\n".join(cfg_lines) + "\n")
        found_cfg = True
    else:
        print("警告: 安装包内未找到 .cfg 文件且无法从文件名解析版本号，将使用默认启动参数。", file=sys.stderr)

if not found_ico:
    print("警告: 安装包内未找到应用图标 (.ico)。", file=sys.stderr)

print(f"解包完成: app.jar, cfg={found_cfg}, ico={found_ico}, 内置字体={fonts_found}")
PY
else
  # 备选模式
  # 从已安装好的 Windows 目录直接复制文件
  cp "$WINDOWS_DIR/app/app.jar" "$INSTALL_DIR/app/"
  if [[ -d "$WINDOWS_DIR/app/Kuromi" ]]; then
    mkdir -p "$INSTALL_DIR/app/Kuromi"
    cp "$WINDOWS_DIR/app/Kuromi/"* "$INSTALL_DIR/app/Kuromi/"
  fi
  if [[ -f "$WINDOWS_DIR/app/Pure Writer 2.cfg" ]]; then
    cp "$WINDOWS_DIR/app/Pure Writer 2.cfg" "$INSTALL_DIR/app/"
  else
    for cfg in "$WINDOWS_DIR/app/"*.cfg; do
      if [[ -f "$cfg" ]]; then
        cp "$cfg" "$INSTALL_DIR/app/Pure Writer 2.cfg"
        break
      fi
    done
  fi
  if [[ -f "$WINDOWS_DIR/Pure Writer 2.ico" ]]; then
    cp "$WINDOWS_DIR/Pure Writer 2.ico" "$INSTALL_DIR/"
  fi
  WIN_FONTS_DIR=""
  if [[ -d "$WINDOWS_DIR/runtime.bak/lib/fonts" ]]; then
    WIN_FONTS_DIR="$WINDOWS_DIR/runtime.bak/lib/fonts"
  elif [[ -d "$WINDOWS_DIR/runtime/lib/fonts" ]]; then
    WIN_FONTS_DIR="$WINDOWS_DIR/runtime/lib/fonts"
  fi
  if [[ -n "$WIN_FONTS_DIR" ]]; then
    while IFS= read -r -d '' f; do
      cp "$f" "$INSTALL_DIR/runtime/lib/fonts/$(basename "$f")"
      chmod 644 "$INSTALL_DIR/runtime/lib/fonts/$(basename "$f")"
    done < <(find "$WIN_FONTS_DIR" -maxdepth 1 -type f \( -iname '*.ttf' -o -iname '*.otf' \) -print0)
  fi
fi

# 2. 构建可写的 Linux Java 运行时叠加目录，使 java.home 指向 $INSTALL_DIR/runtime
RT_DIR="$INSTALL_DIR/runtime"
mkdir -p "$RT_DIR/bin" "$RT_DIR/lib/server" "$RT_DIR/lib/fonts"
chmod 755 "$RT_DIR/lib/fonts"

# 复制核心可执行文件与动态库实体，防止 OpenJDK 通过 realpath 回溯到系统 JDK 路径
cp "$SYSTEM_JDK/bin/java" "$RT_DIR/bin/java"
cp "$SYSTEM_JDK/lib/libjli.so" "$RT_DIR/lib/libjli.so"
cp "$SYSTEM_JDK/lib/server/libjvm.so" "$RT_DIR/lib/server/libjvm.so"

for top in conf legal release; do
  if [[ -e "$SYSTEM_JDK/$top" ]]; then
    ln -sfn "$SYSTEM_JDK/$top" "$RT_DIR/$top"
  fi
done

for item in "$SYSTEM_JDK"/lib/*; do
  base="$(basename "$item")"
  if [[ "$base" == "libjli.so" || "$base" == "server" || "$base" == "fonts" ]]; then
    continue
  fi
  ln -sfn "$item" "$RT_DIR/lib/$base"
done

for item in "$SYSTEM_JDK"/lib/server/*; do
  base="$(basename "$item")"
  if [[ "$base" == "libjvm.so" ]]; then
    continue
  fi
  ln -sfn "$item" "$RT_DIR/lib/server/$base"
done

# 3. 复制用户通过 --extra-fonts 传入的额外字体
copy_font_file() {
  local src="$1"
  local name
  name="$(basename "$src")"
  cp "$src" "$RT_DIR/lib/fonts/$name"
  chmod 644 "$RT_DIR/lib/fonts/$name"
}

for extra in "${EXTRA_FONTS[@]+"${EXTRA_FONTS[@]}"}"; do
  if [[ -f "$extra" ]]; then
    copy_font_file "$extra"
  elif [[ -d "$extra" ]]; then
    while IFS= read -r -d '' f; do
      copy_font_file "$f"
    done < <(find "$extra" -maxdepth 1 -type f \( -iname '*.ttf' -o -iname '*.otf' \) -print0)
  else
    echo "警告: 未找到额外字体路径: $extra" >&2
  fi
done

# 4. 获取 pure-writer-linux-agent.jar
TARGET_AGENT_JAR="$INSTALL_DIR/agent/pure-writer-linux-agent.jar"
download_agent_jar() {
  local url="$1"
  local dest="$2"
  echo "正在从 $url 下载 pure-writer-linux-agent.jar ..."
  if command -v curl >/dev/null 2>&1; then
    curl -fSL --connect-timeout 15 --retry 2 "$url" -o "$dest"
  elif command -v wget >/dev/null 2>&1; then
    wget -q --timeout=15 -O "$dest" "$url"
  else
    echo "错误: 系统中未安装 curl 或 wget。" >&2
    return 1
  fi
}

# 调用 Makefile 在本地编译打包 pure-writer-linux-agent.jar
run_local_build() {
  if ! command -v make >/dev/null 2>&1; then
    echo "错误: 系统中未安装 make，无法执行本地构建。" >&2
    return 1
  fi
  make -C "$SCRIPT_DIR" JDK="$SYSTEM_JDK" OUT_JAR="$TARGET_AGENT_JAR"
}

if [[ "$AGENT_MODE" == "local" ]]; then
  if [[ ! -f "$LOCAL_JAR" ]]; then
    echo "错误: 找不到本地 JAR 文件: $LOCAL_JAR" >&2
    exit 1
  fi
  cp "$LOCAL_JAR" "$TARGET_AGENT_JAR"
elif [[ "$AGENT_MODE" == "build" ]]; then
  run_local_build
else
  if ! download_agent_jar "$JAR_URL" "$TARGET_AGENT_JAR"; then
    rm -f "$TARGET_AGENT_JAR"
    echo "警告: 从 $JAR_URL 下载 pure-writer-linux-agent.jar 失败。" >&2
    if [[ -t 0 && -x "$SYSTEM_JDK/bin/javac" ]]; then
      read -r -p "是否改为使用本地 make 手动构建？[Y/n] " fallback_ans
      if [[ "${fallback_ans:-Y}" =~ ^[Yy]$ ]]; then
        run_local_build
      else
        echo "已取消。你也可以稍后通过 --build 或 --local-jar <路径> 重试。" >&2
        exit 1
      fi
    else
      echo "提示: 若当前处于离线环境或 Release 不可用，请改用 --build（需要 javac 17+ 与 make）或 --local-jar <路径>。" >&2
      exit 1
    fi
  fi
fi
chmod 644 "$TARGET_AGENT_JAR"

# 4.5 自动检测并下载对应版本的 Linux 原生 lib7-Zip-JBinding 平台包
if [[ "$NO_SEVENZIP" != true ]]; then
  LIBS_DIR="$INSTALL_DIR/libs"
  mkdir -p "$LIBS_DIR"

  if [[ -n "$SEVENZIP_JAR" ]]; then
    if [[ ! -f "$SEVENZIP_JAR" ]]; then
      echo "错误: 找不到本地 sevenzipjbinding JAR 文件: $SEVENZIP_JAR" >&2
      exit 1
    fi
    cp "$SEVENZIP_JAR" "$LIBS_DIR/sevenzipjbinding-linux.jar"
    chmod 644 "$LIBS_DIR/sevenzipjbinding-linux.jar"
    echo "已安装本地 sevenzipjbinding 平台包: $LIBS_DIR/sevenzipjbinding-linux.jar"
  else
    SZ_SOURCE_JAR=""
    if [[ -d "$INSTALL_DIR/app/Kuromi" ]]; then
      SZ_SOURCE_JAR="$(ls -1 "$INSTALL_DIR/app/Kuromi/"*.jar 2>/dev/null | sort -Vr | head -n 1 || true)"
    fi
    if [[ -z "$SZ_SOURCE_JAR" && -f "$INSTALL_DIR/app/app.jar" ]]; then
      SZ_SOURCE_JAR="$INSTALL_DIR/app/app.jar"
    fi

    SZ_VER=""
    if [[ -n "$SZ_SOURCE_JAR" ]] && command -v python3 >/dev/null 2>&1; then
      SZ_VER="$(python3 - "$SZ_SOURCE_JAR" <<'PY'
import re, struct, sys, zipfile
try:
    with zipfile.ZipFile(sys.argv[1]) as z:
        b = z.read("net/sf/sevenzipjbinding/SevenZip.class")
except Exception:
    sys.exit(0)
pos = 8
cp_count = struct.unpack_from(">H", b, pos)[0]
pos += 2
idx = 1
while idx < cp_count:
    tag = b[pos]
    pos += 1
    if tag == 1:
        l = struct.unpack_from(">H", b, pos)[0]
        s = b[pos+2:pos+2+l].decode("utf-8", errors="ignore")
        if re.fullmatch(r"\d+\.\d+-\d+\.\d+(\.\d+)?", s):
            print(s)
            break
        pos += 2 + l
        idx += 1
    elif tag in (3, 4):
        pos += 4; idx += 1
    elif tag in (5, 6):
        pos += 8; idx += 2
    elif tag in (7, 8, 16, 19, 20):
        pos += 2; idx += 1
    elif tag in (9, 10, 11, 12, 17, 18):
        pos += 4; idx += 1
    elif tag == 15:
        pos += 3; idx += 1
    else:
        break
PY
)"
    fi

    ARCH_TAG=""
    case "$(uname -m)" in
      x86_64|amd64) ARCH_TAG="linux-amd64" ;;
      aarch64|arm64) ARCH_TAG="linux-arm64" ;;
      *) ARCH_TAG="" ;;
    esac

    if [[ -n "$SZ_VER" && ( -n "$SEVENZIP_URL" || -n "$ARCH_TAG" ) ]]; then
      SZ_OUT="$LIBS_DIR/sevenzipjbinding-${ARCH_TAG:-linux}.jar"
      SZ_DOWNLOADED=false

      download_sz_url() {
        local url="$1"
        local dest="$2"
        if command -v curl >/dev/null 2>&1; then
          curl -fSL --connect-timeout 15 --retry 2 "$url" -o "$dest" >/dev/null 2>&1
        elif command -v wget >/dev/null 2>&1; then
          wget -q --timeout=15 -O "$dest" "$url" >/dev/null 2>&1
        else
          return 1
        fi
      }

      if [[ -n "$SEVENZIP_URL" ]]; then
        echo "正在从 $SEVENZIP_URL 下载 sevenzipjbinding 平台包..."
        if download_sz_url "$SEVENZIP_URL" "$SZ_OUT"; then
          SZ_DOWNLOADED=true
        fi
      else
        URL_SINGLE="https://repo1.maven.org/maven2/net/sf/sevenzipjbinding/sevenzipjbinding-${ARCH_TAG}/${SZ_VER}/sevenzipjbinding-${ARCH_TAG}-${SZ_VER}.jar"
        URL_ALL="https://repo1.maven.org/maven2/net/sf/sevenzipjbinding/sevenzipjbinding-all-platforms/${SZ_VER}/sevenzipjbinding-all-platforms-${SZ_VER}.jar"
        echo "检测到 SevenZipJBinding 版本 ${SZ_VER}，正在从 Maven Central 下载 ${ARCH_TAG} 原生库..."
        if download_sz_url "$URL_SINGLE" "$SZ_OUT"; then
          SZ_DOWNLOADED=true
        elif download_sz_url "$URL_ALL" "$SZ_OUT"; then
          SZ_DOWNLOADED=true
        fi
      fi

      if [[ "$SZ_DOWNLOADED" == true && -s "$SZ_OUT" ]]; then
        chmod 644 "$SZ_OUT"
        echo "已安装 Linux 原生 SevenZipJBinding: $SZ_OUT"
      else
        rm -f "$SZ_OUT"
        echo "警告: 下载 sevenzipjbinding (${SZ_VER}) 失败，已跳过（不影响主程序启动，后续可使用 --sevenzip-jar 手动补充）。" >&2
      fi
    elif [[ -z "$SZ_VER" ]]; then
      echo "提示: 未检测到 SevenZipJBinding 版本信息，已跳过 Linux 7-Zip 原生库下载。" >&2
    else
      echo "警告: 架构 $(uname -m) 暂无预设的单平台 sevenzipjbinding 包，可使用 --sevenzip-jar 手动指定。" >&2
    fi
  fi
fi

# 5. 根据是否为 root 决定系统级或用户级桌面集成路径
if [[ "$EUID" -eq 0 ]]; then
  BIN_DIR="/usr/local/bin"
  APPS_DIR="/usr/share/applications"
  ICON_OUT="/usr/share/icons/hicolor/256x256/apps/pure-writer-2.png"
  FONT_LINK_DIR="/usr/local/share/fonts/pure-writer-2"
else
  DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
  BIN_DIR="$HOME/.local/bin"
  APPS_DIR="$DATA_HOME/applications"
  ICON_OUT="$DATA_HOME/icons/hicolor/256x256/apps/pure-writer-2.png"
  FONT_LINK_DIR="$DATA_HOME/fonts/pure-writer-2"
fi

# 软链接字体到系统/用户 Fontconfig 目录并刷新缓存
mkdir -p "$FONT_LINK_DIR"
while IFS= read -r -d '' f; do
  ln -sfn "$f" "$FONT_LINK_DIR/$(basename "$f")"
done < <(find "$RT_DIR/lib/fonts" -maxdepth 1 -type f \( -iname '*.ttf' -o -iname '*.otf' \) -print0)

if command -v fc-cache >/dev/null 2>&1; then
  fc-cache -f "$FONT_LINK_DIR" || true
fi

# 从 .ico 中提取最大分辨率帧并保存为 256x256 PNG 图标
if [[ -f "$INSTALL_DIR/Pure Writer 2.ico" ]]; then
  mkdir -p "$(dirname "$ICON_OUT")"
  if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
    python3 - "$INSTALL_DIR/Pure Writer 2.ico" "$ICON_OUT" <<'PY'
import sys
from PIL import Image

im = Image.open(sys.argv[1])
sizes = im.info.get("sizes")
if sizes:
    im.size = max(sizes, key=lambda s: s[0] * s[1])
im = im.convert("RGBA")
if im.size != (256, 256):
    im = im.resize((256, 256), Image.Resampling.LANCZOS)
im.save(sys.argv[2], "PNG")
PY
  elif command -v magick >/dev/null 2>&1; then
    magick "$INSTALL_DIR/Pure Writer 2.ico" -thumbnail 256x256 -flatten "$ICON_OUT" || true
  elif command -v convert >/dev/null 2>&1; then
    convert "$INSTALL_DIR/Pure Writer 2.ico" -thumbnail 256x256 "$ICON_OUT" || true
  else
    echo "警告: 未检测到 Python Pillow 或 ImageMagick，已跳过 PNG 图标转换。" >&2
  fi
fi

# 渲染启动脚本与 .desktop 桌面快捷方式
sed -e "s|@INSTALL_DIR@|$INSTALL_DIR|g" -e "s|@SYSTEM_JDK@|$SYSTEM_JDK|g" \
  "$SCRIPT_DIR/templates/pure-writer-2.sh.in" > "$INSTALL_DIR/pure-writer-2.sh"
chmod +x "$INSTALL_DIR/pure-writer-2.sh"

mkdir -p "$BIN_DIR"
ln -sfn "$INSTALL_DIR/pure-writer-2.sh" "$BIN_DIR/pure-writer-2"

mkdir -p "$APPS_DIR"
sed -e "s|@INSTALL_DIR@|$INSTALL_DIR|g" \
  "$SCRIPT_DIR/templates/pure-writer-2.desktop.in" > "$APPS_DIR/pure-writer-2.desktop"
chmod 644 "$APPS_DIR/pure-writer-2.desktop"

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPS_DIR" 2>/dev/null || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t "$(dirname "$(dirname "$(dirname "$ICON_OUT")")")" 2>/dev/null || true
fi

# 若通过 sudo 安装，将 app 与 runtime/lib/fonts 归属权交给原用户，方便软件内自动更新或下载字体
if [[ "$EUID" -eq 0 && -n "${SUDO_USER:-}" ]]; then
  SUDO_GROUP="$(id -gn "$SUDO_USER")"
  chown -R "$SUDO_USER:$SUDO_GROUP" "$INSTALL_DIR/app" "$INSTALL_DIR/runtime/lib/fonts"
fi

echo "安装成功！Pure Writer 2 已安装至: $INSTALL_DIR"
echo "你可以直接在系统应用菜单中搜索 Pure Writer 2 / 纯纯写作 2，即可运行"
echo "或运行命令: $BIN_DIR/pure-writer-2"

# 解析目标用户的 home 与桌面目录
resolve_target_home() {
  if [[ "$EUID" -eq 0 && -n "${SUDO_USER:-}" ]]; then
    local home_dir
    home_dir="$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)"
    if [[ -n "$home_dir" ]]; then
      printf '%s\n' "$home_dir"
      return 0
    fi
  fi
  printf '%s\n' "$HOME"
}

detect_desktop_dir() {
  local target_home
  target_home="$(resolve_target_home)"
  local user_dirs="$target_home/.config/user-dirs.dirs"
  if [[ -f "$user_dirs" ]]; then
    local line
    line="$(grep -E '^XDG_DESKTOP_DIR=' "$user_dirs" | tail -n 1 || true)"
    if [[ -n "$line" ]]; then
      local val="${line#XDG_DESKTOP_DIR=}"
      val="${val%\"}"
      val="${val#\"}"
      val="${val%\'}"
      val="${val#\'}"
      val="${val//\$HOME/$target_home}"
      val="${val//\$\{HOME\}/$target_home}"
      if [[ -n "$val" && "$val" != "$target_home" && -d "$val" ]]; then
        printf '%s\n' "$val"
        return 0
      fi
    fi
  fi
  if [[ "$EUID" -ne 0 ]] && command -v xdg-user-dir >/dev/null 2>&1; then
    local xdg_desk
    xdg_desk="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
    if [[ -n "$xdg_desk" && "$xdg_desk" != "$target_home" && -d "$xdg_desk" ]]; then
      printf '%s\n' "$xdg_desk"
      return 0
    fi
  fi
  if [[ -d "$target_home/桌面" ]]; then
    printf '%s\n' "$target_home/桌面"
    return 0
  fi
  if [[ -d "$target_home/Desktop" ]]; then
    printf '%s\n' "$target_home/Desktop"
    return 0
  fi
  return 1
}

# 安装完成，是否在桌面创建启动图标
CREATE_DESKTOP=false
if [[ "$DESKTOP_SHORTCUT" == "yes" ]]; then
  CREATE_DESKTOP=true
elif [[ "$DESKTOP_SHORTCUT" == "no" ]]; then
  CREATE_DESKTOP=false
elif [[ -t 0 ]]; then
  read -r -p "是否在桌面创建启动图标？[Y/n] " desktop_ans
  if [[ "${desktop_ans:-Y}" =~ ^[Yy]$ ]]; then
    CREATE_DESKTOP=true
  fi
else
  CREATE_DESKTOP=true
fi

if [[ "$CREATE_DESKTOP" == true ]]; then
  DESKTOP_DIR="$(detect_desktop_dir || true)"
  if [[ -n "$DESKTOP_DIR" && -d "$DESKTOP_DIR" ]]; then
    DESKTOP_ICON_FILE="$DESKTOP_DIR/pure-writer-2.desktop"
    cp "$APPS_DIR/pure-writer-2.desktop" "$DESKTOP_ICON_FILE"
    chmod 755 "$DESKTOP_ICON_FILE"
    if [[ "$EUID" -eq 0 && -n "${SUDO_USER:-}" ]]; then
      SUDO_GROUP="$(id -gn "$SUDO_USER")"
      chown "$SUDO_USER:$SUDO_GROUP" "$DESKTOP_ICON_FILE"
    elif command -v gio >/dev/null 2>&1; then
      gio set "$DESKTOP_ICON_FILE" metadata::trusted true 2>/dev/null || true
    fi
    echo "已在桌面创建启动图标！"
  else
    echo "警告: 未找到桌面目录，已跳过创建桌面启动图标。" >&2
  fi
fi
