#!/usr/bin/env bash
set -euo pipefail

# 默认卸载路径为 /opt/PureWriter2
INSTALL_DIR="/opt/PureWriter2"

usage() {
  cat <<EOF
用法: $(basename "$0") [--prefix <dir>]

卸载 Pure Writer 2 的 Linux 安装目录与兼容层集成文件。
用户的写作数据（\$HOME/PureWriter 与 \$HOME/.java/.userPrefs）将被完整保留。
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefix)
      INSTALL_DIR="${2:?--prefix 缺少路径参数}"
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

# 若目标目录不可写且当前非 root，提示使用 sudo
if [[ -e "$INSTALL_DIR" && ! -w "$INSTALL_DIR" && "$EUID" -ne 0 ]]; then
  echo "错误: 对 '$INSTALL_DIR' 没有删除权限，请使用 sudo 运行:" >&2
  echo "  sudo $0 --prefix \"$INSTALL_DIR\"" >&2
  exit 1
fi

rm -rf "$INSTALL_DIR"

# 根据当前权限清理系统级或用户级快捷方式与字体软链接
if [[ "$EUID" -eq 0 ]]; then
  rm -f /usr/local/bin/pure-writer-2
  rm -f /usr/share/applications/pure-writer-2.desktop
  rm -f /usr/share/icons/hicolor/256x256/apps/pure-writer-2.png
  rm -rf /usr/local/share/fonts/pure-writer-2
  command -v fc-cache >/dev/null 2>&1 && fc-cache -f /usr/local/share/fonts 2>/dev/null || true
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/share/applications 2>/dev/null || true
else
  DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
  rm -f "$HOME/.local/bin/pure-writer-2"
  rm -f "$DATA_HOME/applications/pure-writer-2.desktop"
  rm -f "$DATA_HOME/icons/hicolor/256x256/apps/pure-writer-2.png"
  rm -rf "$DATA_HOME/fonts/pure-writer-2"
  command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$DATA_HOME/fonts" 2>/dev/null || true
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$DATA_HOME/applications" 2>/dev/null || true
fi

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
  local target_home="$1"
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
  return 1
}

TARGET_HOME="$(resolve_target_home)"
DESKTOP_DIR="$(detect_desktop_dir "$TARGET_HOME" || true)"
if [[ -n "$DESKTOP_DIR" ]]; then
  rm -f "$DESKTOP_DIR/pure-writer-2.desktop"
fi
rm -f "$TARGET_HOME/Desktop/pure-writer-2.desktop" "$TARGET_HOME/桌面/pure-writer-2.desktop"

echo "已卸载 Pure Writer 2 Linux"
