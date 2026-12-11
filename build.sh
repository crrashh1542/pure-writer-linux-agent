#!/usr/bin/env bash
set -euo pipefail

# 获取脚本所在目录并初始化默认参数
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
JDK_ARG=""
OUT_JAR="$SCRIPT_DIR/build/pure-writer-linux-agent.jar"

usage() {
  cat <<EOF
用法: $(basename "$0") [--jdk <jdk-home>] [--out <output-jar>]

编译并打包 pure-writer-linux-agent.jar，目标字节码为 Java 17
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --jdk)
      JDK_ARG="${2:?--jdk 缺少路径参数}"
      shift 2
      ;;
    --out)
      OUT_JAR="${2:?--out 缺少输出路径}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# 校验候选目录是否为有效的 JDK 17+ 版本
check_jdk() {
  local candidate="$1"
  local javac_bin="$candidate/bin/javac"
  local jar_bin="$candidate/bin/jar"
  [[ -x "$javac_bin" && -x "$jar_bin" ]] || return 1
  local ver_str major
  ver_str="$("$javac_bin" -version 2>&1 || true)"
  major="$(printf '%s\n' "$ver_str" | sed -nE 's/^javac ([0-9]+).*/\1/p' | head -n 1)"
  [[ -n "$major" && "$major" -ge 17 ]]
}

# 按优先级自动检测可用的 JDK
detect_jdk() {
  if [[ -n "$JDK_ARG" ]]; then
    if check_jdk "$JDK_ARG"; then
      printf '%s\n' "$JDK_ARG"
      return 0
    fi
    echo "错误: --jdk '$JDK_ARG' 不是有效的 JDK 17+ 目录。" >&2
    return 1
  fi

  if [[ -n "${JAVA_HOME:-}" ]] && check_jdk "$JAVA_HOME"; then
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
    if check_jdk "$dir"; then
      printf '%s\n' "$dir"
      return 0
    fi
  done

  if command -v javac >/dev/null 2>&1; then
    local resolved
    resolved="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
    if check_jdk "$resolved"; then
      printf '%s\n' "$resolved"
      return 0
    fi
  fi

  echo "错误: 未找到 JDK 17 或更高版本。" >&2
  return 1
}

JDK_HOME="$(detect_jdk)"
JAVAC_BIN="$JDK_HOME/bin/javac"
JAR_BIN="$JDK_HOME/bin/jar"

CLASSES_DIR="$SCRIPT_DIR/build/classes"
rm -rf "$CLASSES_DIR"
mkdir -p "$CLASSES_DIR" "$(dirname "$OUT_JAR")"

# 使用 --release 17 编译，确保所有 JDK/JRE 17+ 运行时均可加载
"$JAVAC_BIN" --release 17 -d "$CLASSES_DIR" "$SCRIPT_DIR"/agent/src/com/crrashh/pwlinuxagent/*.java
"$JAR_BIN" cfm "$OUT_JAR" "$SCRIPT_DIR/agent/MANIFEST.MF" -C "$CLASSES_DIR" .

echo "已构建 $OUT_JAR！"
