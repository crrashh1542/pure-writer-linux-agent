package com.crrashh.pwlinuxagent;

import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.nio.charset.StandardCharsets;
import java.security.ProtectionDomain;

/**
 * 兼容 Java 17+ 的 Agent 入口，用于在 class 加载阶段注入 Linux 兼容修复
 * 1. 通过 {@link LinuxFixes#setFontField(Object, String[])} 扩充 Linux 端字体菜单列表。
 * 2. 将 {@code java.awt.Desktop.browse} 与 {@code isSupported} 重定向至 {@link LinuxFixes}，
 *    使非 GNOME 无需 GVFS 也能正常拉起浏览器
 */
public final class PwLinuxAgent {
    private static final byte[] NEEDLE_NOTO = "Noto Sans CJK SC".getBytes(StandardCharsets.UTF_8);
    private static final byte[] NEEDLE_LXGW = "LXGW Bright GB Light".getBytes(StandardCharsets.UTF_8);
    private static final byte[] NEEDLE_DESKTOP = "java/awt/Desktop".getBytes(StandardCharsets.UTF_8);

    private PwLinuxAgent() {}

    /**
     * JVM Agent 预加载入口
     */
    public static void premain(String agentArgs, Instrumentation inst) {
        inst.addTransformer(new Transformer());
    }

    /**
     * 判断候选类是否属于 Pure Writer 2 且匹配特征字节，未命中或修补失败时返回 {@code null}
     */
    public static byte[] transformClassBytes(String className, byte[] classfileBuffer) {
        if (className == null || !className.startsWith("com/drakeet/writer/") || classfileBuffer == null) {
            return null;
        }
        boolean patchFonts = containsBytes(classfileBuffer, NEEDLE_NOTO)
                && containsBytes(classfileBuffer, NEEDLE_LXGW);
        boolean patchDesktop = containsBytes(classfileBuffer, NEEDLE_DESKTOP);
        if (!patchFonts && !patchDesktop) {
            return null;
        }
        try {
            return ClassFilePatcher.patch(classfileBuffer, patchFonts, patchDesktop);
        } catch (Throwable t) {
            System.err.println("[pure-writer-linux-agent] 警告：转换类 " + className + " 失败: " + t);
            return null;
        }
    }

    private static final class Transformer implements ClassFileTransformer {
        @Override
        public byte[] transform(
                ClassLoader loader,
                String className,
                Class<?> classBeingRedefined,
                ProtectionDomain protectionDomain,
                byte[] classfileBuffer) {
            return transformClassBytes(className, classfileBuffer);
        }
    }

    private static boolean containsBytes(byte[] haystack, byte[] needle) {
        if (needle.length == 0 || haystack.length < needle.length) {
            return false;
        }
        int limit = haystack.length - needle.length;
        outer:
        for (int i = 0; i <= limit; i++) {
            if (haystack[i] != needle[0]) {
                continue;
            }
            for (int j = 1; j < needle.length; j++) {
                if (haystack[i + j] != needle[j]) {
                    continue outer;
                }
            }
            return true;
        }
        return false;
    }
}
