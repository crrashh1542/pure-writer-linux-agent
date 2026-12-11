package com.crrashh.pwlinuxagent;

import java.awt.Desktop;
import java.awt.Font;
import java.io.File;
import java.io.IOException;
import java.lang.ProcessBuilder.Redirect;
import java.lang.reflect.Field;
import java.net.URI;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;

/**
 * 注入到 Linux Pure Writer 2 中的运行时兼容辅助类
 */
public final class LinuxFixes {
    private static final String[] CURATED_FONTS = {
        "MiSans",
        "LXGW Bright GB Light",
        "LXGW Bright GB Regular",
        "LXGW Bright TC Light",
        "LXGW WenKai GB",
        "LXGW WenKai TC Regular",
        "LXGW Neo XiHei",
        "Klee One Regular",
        "Klee One SemiBold",
        "Sarasa Gothic SC",
        "Xiaolai SC",
        "Astalia",
        "Huiwen-mincho",
        "Huiwen-mincho-GBK"
    };

    private static final ConcurrentHashMap<String, String> FONT_FIELDS = new ConcurrentHashMap<>();
    private static volatile boolean fontsLogged = false;

    private LinuxFixes() {}

    /**
     * 记录目标类中存放字体菜单列表的字段名，供 {@link #setFontField} 反射赋值
     */
    public static void registerFontField(String className, String fieldName) {
        if (className != null && fieldName != null) {
            FONT_FIELDS.put(className, fieldName);
        }
    }

    /**
     * 替换字体菜单类构造方法中对 {@code fontArray} 的 {@code putfield} 指令
     */
    public static void setFontField(Object instance, String[] orig) {
        String[] augmented = augmentFonts(orig);
        if (instance == null) {
            return;
        }
        Class<?> cls = instance.getClass();
        String fieldName = FONT_FIELDS.get(cls.getName());
        try {
            Field target = null;
            if (fieldName != null) {
                target = cls.getDeclaredField(fieldName);
            } else {
                for (Field f : cls.getDeclaredFields()) {
                    if (f.getType() == String[].class) {
                        target = f;
                        break;
                    }
                }
            }
            if (target != null) {
                target.setAccessible(true);
                target.set(instance, augmented);
            }
        } catch (Throwable t) {
            System.err.println("[pure-writer-linux-agent] 写入扩充后的字体字段失败: " + t);
        }
    }

    /**
     * 扩充字体菜单列表
     * 加入预设常用字体，自动扫描 {@code ${java.home}/lib/fonts/} 下的 TTF/OTF 字体
     */
    public static String[] augmentFonts(String[] orig) {
        if (orig == null) {
            return null;
        }
        boolean hasNoto = false;
        for (String s : orig) {
            if ("Noto Sans CJK SC".equals(s)) {
                hasNoto = true;
                break;
            }
        }
        if (!hasNoto) {
            return orig;
        }

        LinkedHashSet<String> set = new LinkedHashSet<>();
        for (String font : CURATED_FONTS) {
            set.add(font);
        }

        String javaHome = System.getProperty("java.home");
        if (javaHome != null && !javaHome.isEmpty()) {
            File fontsDir = new File(javaHome, "lib/fonts");
            File[] files = fontsDir.listFiles();
            if (files != null) {
                for (File f : files) {
                    String lower = f.getName().toLowerCase(Locale.ROOT);
                    if (f.isFile() && (lower.endsWith(".ttf") || lower.endsWith(".otf"))) {
                        try {
                            Font parsed = Font.createFont(Font.TRUETYPE_FONT, f);
                            String fontName = parsed.getFontName(Locale.US);
                            if (fontName == null || fontName.isBlank()) {
                                fontName = parsed.getFontName();
                            }
                            if (fontName != null && !fontName.isBlank()) {
                                set.add(fontName);
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                }
            }
        }

        for (String s : orig) {
            if (s != null && !s.isBlank()) {
                set.add(s);
            }
        }

        if (!fontsLogged) {
            fontsLogged = true;
            System.out.println("[pure-writer-linux-agent] Augmented Linux font list (size=" + set.size() + ")");
        }
        return set.toArray(new String[0]);
    }

    /**
     * 替换 {@link Desktop#isSupported(Desktop.Action)}
     * 当系统中存在 Linux 桌面打开器时，将 {@code BROWSE} 视为受支持
     */
    public static boolean isSupported(Desktop desktop, Desktop.Action action) {
        if (action == Desktop.Action.BROWSE && findLinuxOpener() != null) {
            return true;
        }
        return desktop != null && desktop.isSupported(action);
    }

    /**
     * 替换 {@link Desktop#browse(URI)}
     * 当缺少 GVFS 判定不支持 {@code BROWSE} 时，自动回退使用 {@code xdg-open}、{@code kde-open} 或 {@code gio open} 拉起浏览器。
     */
    public static void browse(Desktop desktop, URI uri) throws IOException {
        Objects.requireNonNull(uri, "uri");
        if (desktop != null && desktop.isSupported(Desktop.Action.BROWSE)) {
            try {
                desktop.browse(uri);
                return;
            } catch (UnsupportedOperationException | IOException ignored) {
                // 回退到 Linux 桌面打开器
            }
        }

        String[] cmd = buildOpenCommand(uri.toString());
        if (cmd == null) {
            throw new IOException("未找到可用的 Linux 浏览器打开命令（已尝试 xdg-open、kde-open、gio）");
        }

        String safeTarget = sanitizeUriForLog(uri);
        System.out.println("[pure-writer-linux-agent] Launching browser via " + cmd[0] + " for " + safeTarget);

        ProcessBuilder pb = new ProcessBuilder(cmd);
        pb.redirectInput(Redirect.PIPE);
        pb.redirectOutput(Redirect.DISCARD);
        pb.redirectError(Redirect.DISCARD);
        Process proc = pb.start();
        try {
            proc.getOutputStream().close();
        } catch (IOException ignored) {
        }
    }

    private static String sanitizeUriForLog(URI uri) {
        String scheme = uri.getScheme();
        String host = uri.getHost();
        if (scheme == null) {
            return "<uri>";
        }
        return scheme + "://" + (host != null ? host : "");
    }

    private static String findLinuxOpener() {
        String[] candidates = {"xdg-open", "kde-open", "gio"};
        for (String name : candidates) {
            if (findExecutable(name) != null) {
                return name;
            }
        }
        return null;
    }

    private static String[] buildOpenCommand(String url) {
        String xdg = findExecutable("xdg-open");
        if (xdg != null) {
            return new String[]{xdg, url};
        }
        String kde = findExecutable("kde-open");
        if (kde != null) {
            return new String[]{kde, url};
        }
        String gio = findExecutable("gio");
        if (gio != null) {
            return new String[]{gio, "open", url};
        }
        return null;
    }

    private static String findExecutable(String name) {
        String[] standardPaths = {"/usr/bin/" + name, "/bin/" + name, "/usr/local/bin/" + name};
        for (String p : standardPaths) {
            File f = new File(p);
            if (f.isFile() && f.canExecute()) {
                return f.getAbsolutePath();
            }
        }
        String pathEnv = System.getenv("PATH");
        if (pathEnv != null && !pathEnv.isEmpty()) {
            for (String dir : pathEnv.split(File.pathSeparator)) {
                if (dir.isEmpty()) {
                    continue;
                }
                File f = new File(dir, name);
                if (f.isFile() && f.canExecute()) {
                    return f.getAbsolutePath();
                }
            }
        }
        return null;
    }
}
