SHELL := /usr/bin/env bash

BUILD_DIR ?= build
OUT_JAR ?= $(BUILD_DIR)/pure-writer-linux-agent.jar
JAVA_RELEASE ?= 17
JDK ?=

MANIFEST := agent/MANIFEST.MF
SRCS := $(wildcard agent/src/com/crrashh/pwlinuxagent/*.java)

.PHONY: all build clean help

# 默认编译打包兼容层 Agent JAR
all: build

build: $(OUT_JAR)

$(OUT_JAR): $(SRCS) $(MANIFEST)
	@set -euo pipefail; \
	check_jdk() { \
		local cand="$$1"; \
		local jc="$$cand/bin/javac"; \
		local jr="$$cand/bin/jar"; \
		[[ -x "$$jc" && -x "$$jr" ]] || return 1; \
		local ver major; \
		ver="$$( "$$jc" -version 2>&1 || true )"; \
		major="$$( printf '%s\n' "$$ver" | sed -nE 's/^javac ([0-9]+).*/\1/p' | head -n 1 )"; \
		[[ -n "$$major" && "$$major" -ge $(JAVA_RELEASE) ]]; \
	}; \
	jdk_home=""; \
	if [[ -n "$(JDK)" ]]; then \
		if check_jdk "$(JDK)"; then \
			jdk_home="$(JDK)"; \
		else \
			echo "错误: JDK='$(JDK)' 不是有效的 JDK $(JAVA_RELEASE)+ 目录。" >&2; \
			exit 1; \
		fi; \
	elif [[ -n "$${JAVA_HOME:-}" ]] && check_jdk "$$JAVA_HOME"; then \
		jdk_home="$$JAVA_HOME"; \
	else \
		if [[ -d /usr/lib/jvm ]]; then \
			while IFS= read -r dir; do \
				[[ -d "$$dir" ]] || continue; \
				if check_jdk "$$dir"; then \
					jdk_home="$$dir"; \
					break; \
				fi; \
			done < <(ls -1dr /usr/lib/jvm/* 2>/dev/null || true); \
		fi; \
		if [[ -z "$$jdk_home" ]] && command -v javac >/dev/null 2>&1; then \
			resolved="$$(dirname "$$(dirname "$$(readlink -f "$$(command -v javac)")")")"; \
			if check_jdk "$$resolved"; then \
				jdk_home="$$resolved"; \
			fi; \
		fi; \
	fi; \
	if [[ -z "$$jdk_home" ]]; then \
		echo "错误: 未找到 JDK $(JAVA_RELEASE) 或更高版本。" >&2; \
		exit 1; \
	fi; \
	tmp_cls="$$(mktemp -d)"; \
	trap 'rm -rf "$$tmp_cls"' EXIT; \
	mkdir -p "$$(dirname "$(OUT_JAR)")"; \
	"$$jdk_home/bin/javac" --release $(JAVA_RELEASE) -d "$$tmp_cls" $(SRCS); \
	"$$jdk_home/bin/jar" cfm "$(OUT_JAR)" "$(MANIFEST)" -C "$$tmp_cls" .; \
	echo "已构建 $(OUT_JAR)（使用 $$jdk_home 编译，兼容 Java $(JAVA_RELEASE)+）"

# 清理目录
clean:
	rm -rf "$(BUILD_DIR)"

# 帮助信息
help:
	@echo "用法: make [目标] [变量=值]"
	@echo ""
	@echo "目标:"
	@echo "  all / build   编译打包 pure-writer-linux-agent.jar（默认）"
	@echo "  clean         清理构建目录（$(BUILD_DIR)）"
	@echo "  help          显示此帮助信息"
	@echo ""
	@echo "变量:"
	@echo "  BUILD_DIR     构建输出目录（默认: build）"
	@echo "  OUT_JAR       输出 JAR 路径（默认: $(BUILD_DIR)/pure-writer-linux-agent.jar）"
	@echo "  JAVA_RELEASE  目标 Java 字节码版本（默认: 17）"
	@echo "  JDK           显式指定 JDK 目录（默认自动检测）"
