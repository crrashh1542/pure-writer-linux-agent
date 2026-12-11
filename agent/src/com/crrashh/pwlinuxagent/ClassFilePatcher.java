package com.crrashh.pwlinuxagent;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

/**
 * JVM 字节码修补器
 * 执行等长 3 字节的原位指令替换
 * e.g. 将 {@code putfield} / {@code invokevirtual} 替换为 {@code invokestatic}
 */
final class ClassFilePatcher {
    private static final long MAGIC = 0xCAFEBABEL;
    private static final int ACC_FINAL = 0x0010;

    private static final int OP_INVOKESPECIAL = 0xB7;
    private static final int OP_PUTFIELD = 0xB5;
    private static final int OP_INVOKEVIRTUAL = 0xB6;
    private static final int OP_INVOKESTATIC = 0xB8;

    private static final String HELPER_CLASS = "com/crrashh/pwlinuxagent/LinuxFixes";

    private ClassFilePatcher() {}

    static byte[] patch(byte[] input, boolean patchFonts, boolean patchDesktop) throws IOException {
        if (input == null || input.length < 10 || readU4(input, 0) != MAGIC) {
            return null;
        }

        byte[] buf = input.clone();
        int pos = 8; // 4+2+2，跳过魔数，次版本号，主版本号

        int origCpCount = readU2(buf, pos);
        pos += 2;
        int cpStart = pos;

        String[] utf8 = new String[origCpCount];
        int[] classNameIdx = new int[origCpCount];
        int[] natNameIdx = new int[origCpCount];
        int[] natDescIdx = new int[origCpCount];
        int[] refClassIdx = new int[origCpCount];
        int[] refNatIdx = new int[origCpCount];
        int[] tags = new int[origCpCount];

        int cpIdx = 1;
        while (cpIdx < origCpCount) {
            int tag = buf[pos++] & 0xFF;
            tags[cpIdx] = tag;
            switch (tag) {
                case 1: { // Utf8
                    int len = readU2(buf, pos);
                    pos += 2;
                    utf8[cpIdx] = new String(buf, pos, len, StandardCharsets.UTF_8);
                    pos += len;
                    cpIdx++;
                    break;
                }
                case 3: // Integer
                case 4: // Float
                    pos += 4;
                    cpIdx++;
                    break;
                case 5: // Long
                case 6: // Double
                    pos += 8;
                    cpIdx += 2;
                    break;
                case 7: // Class
                    classNameIdx[cpIdx] = readU2(buf, pos);
                    pos += 2;
                    cpIdx++;
                    break;
                case 8:  // String
                case 16: // MethodType
                case 19: // Module
                case 20: // Package
                    pos += 2;
                    cpIdx++;
                    break;
                case 9:  // Fieldref
                case 10: // Methodref
                case 11: // InterfaceMethodref
                    refClassIdx[cpIdx] = readU2(buf, pos);
                    refNatIdx[cpIdx] = readU2(buf, pos + 2);
                    pos += 4;
                    cpIdx++;
                    break;
                case 12: // NameAndTyp
                    natNameIdx[cpIdx] = readU2(buf, pos);
                    natDescIdx[cpIdx] = readU2(buf, pos + 2);
                    pos += 4;
                    cpIdx++;
                    break;
                case 15: // MethodHandle
                    pos += 3;
                    cpIdx++;
                    break;
                case 17: // Dynamic
                case 18: // InvokeDynamic
                    pos += 4;
                    cpIdx++;
                    break;
                default:
                    return null;
            }
        }
        int cpEnd = pos;

        // 解析类访问标志、当前类、父类与接口列表
        pos += 2; // access_flags
        int thisClassCpIdx = readU2(buf, pos);
        pos += 2;
        String thisClassName = resolveClassName(thisClassCpIdx, utf8, classNameIdx);
        pos += 2; // super_class

        int interfacesCount = readU2(buf, pos);
        pos += 2 + interfacesCount * 2;

        // 记录所有 String[] 类型字段的访问标志偏移量
        int fieldsCount = readU2(buf, pos);
        pos += 2;
        Map<String, Integer> stringArrayFieldFlagOffsets = new HashMap<>();
        for (int i = 0; i < fieldsCount; i++) {
            int flagOffset = pos;
            pos += 2; // access_flags
            int nameIdx = readU2(buf, pos);
            int descIdx = readU2(buf, pos + 2);
            int attrCount = readU2(buf, pos + 4);
            pos += 6;
            String fName = utf8[nameIdx];
            String fDesc = utf8[descIdx];
            if ("[Ljava/lang/String;".equals(fDesc) && fName != null) {
                stringArrayFieldFlagOffsets.put(fName, flagOffset);
            }
            for (int a = 0; a < attrCount; a++) {
                int attrLen = readS4(buf, pos + 2);
                pos += 6 + attrLen;
            }
        }

        // 遍历方法表并按需修补字节码
        CpAppender cpAppender = new CpAppender(origCpCount);
        boolean modified = false;

        int methodsCount = readU2(buf, pos);
        pos += 2;
        for (int m = 0; m < methodsCount; m++) {
            pos += 2; // access_flags
            int mNameIdx = readU2(buf, pos);
            int mAttrCount = readU2(buf, pos + 4);
            pos += 6;
            boolean isInit = "<init>".equals(utf8[mNameIdx]);

            for (int a = 0; a < mAttrCount; a++) {
                int attrNameIdx = readU2(buf, pos);
                int attrLen = readS4(buf, pos + 2);
                int attrPayloadStart = pos + 6;
                if ("Code".equals(utf8[attrNameIdx])) {
                    int codeLen = readS4(buf, attrPayloadStart + 4);
                    int codeStart = attrPayloadStart + 8;
                    boolean seenSuperInit = false;
                    int pc = 0;
                    while (pc < codeLen) {
                        int op = buf[codeStart + pc] & 0xFF;
                        int insnLen = instructionLength(buf, codeStart, pc);
                        if (insnLen <= 0 || pc + insnLen > codeLen) {
                            return null;
                        }

                        if (patchFonts && isInit) {
                            if (op == OP_INVOKESPECIAL) {
                                int mref = readU2(buf, codeStart + pc + 1);
                                String mName = resolveRefName(mref, utf8, refNatIdx, natNameIdx);
                                if ("<init>".equals(mName)) {
                                    seenSuperInit = true;
                                }
                            } else if (op == OP_PUTFIELD && seenSuperInit) {
                                int fref = readU2(buf, codeStart + pc + 1);
                                String owner = resolveRefOwner(fref, utf8, refClassIdx, classNameIdx);
                                String fName = resolveRefName(fref, utf8, refNatIdx, natNameIdx);
                                String fDesc = resolveRefDesc(fref, utf8, refNatIdx, natDescIdx);
                                if (thisClassName != null
                                        && thisClassName.equals(owner)
                                        && "[Ljava/lang/String;".equals(fDesc)
                                        && fName != null) {
                                    LinuxFixes.registerFontField(thisClassName.replace('/', '.'), fName);
                                    Integer flagOff = stringArrayFieldFlagOffsets.get(fName);
                                    if (flagOff != null) {
                                        int oldFlags = readU2(buf, flagOff);
                                        writeU2(buf, flagOff, oldFlags & ~ACC_FINAL);
                                    }
                                    int newRef = cpAppender.addMethodRef(
                                            HELPER_CLASS,
                                            "setFontField",
                                            "(Ljava/lang/Object;[Ljava/lang/String;)V"
                                    );
                                    buf[codeStart + pc] = (byte) OP_INVOKESTATIC;
                                    writeU2(buf, codeStart + pc + 1, newRef);
                                    modified = true;
                                }
                            }
                        }

                        if (patchDesktop && op == OP_INVOKEVIRTUAL) {
                            int mref = readU2(buf, codeStart + pc + 1);
                            String owner = resolveRefOwner(mref, utf8, refClassIdx, classNameIdx);
                            if ("java/awt/Desktop".equals(owner)) {
                                String mName = resolveRefName(mref, utf8, refNatIdx, natNameIdx);
                                String mDesc = resolveRefDesc(mref, utf8, refNatIdx, natDescIdx);
                                if ("browse".equals(mName) && "(Ljava/net/URI;)V".equals(mDesc)) {
                                    int newRef = cpAppender.addMethodRef(
                                            HELPER_CLASS,
                                            "browse",
                                            "(Ljava/awt/Desktop;Ljava/net/URI;)V"
                                    );
                                    buf[codeStart + pc] = (byte) OP_INVOKESTATIC;
                                    writeU2(buf, codeStart + pc + 1, newRef);
                                    modified = true;
                                } else if ("isSupported".equals(mName)
                                        && "(Ljava/awt/Desktop$Action;)Z".equals(mDesc)) {
                                    int newRef = cpAppender.addMethodRef(
                                            HELPER_CLASS,
                                            "isSupported",
                                            "(Ljava/awt/Desktop;Ljava/awt/Desktop$Action;)Z"
                                    );
                                    buf[codeStart + pc] = (byte) OP_INVOKESTATIC;
                                    writeU2(buf, codeStart + pc + 1, newRef);
                                    modified = true;
                                }
                            }
                        }

                        pc += insnLen;
                    }
                }
                pos = attrPayloadStart + attrLen;
            }
        }

        if (!modified) {
            return null;
        }

        byte[] extraCp = cpAppender.toBytes();
        int newCpCount = cpAppender.nextIndex();
        ByteArrayOutputStream out = new ByteArrayOutputStream(buf.length + extraCp.length);
        out.write(buf, 0, 8);
        out.write((newCpCount >>> 8) & 0xFF);
        out.write(newCpCount & 0xFF);
        out.write(buf, cpStart, cpEnd - cpStart);
        out.write(extraCp);
        out.write(buf, cpEnd, buf.length - cpEnd);
        return out.toByteArray();
    }

    private static String resolveClassName(int classIdx, String[] utf8, int[] classNameIdx) {
        if (classIdx <= 0 || classIdx >= classNameIdx.length) {
            return null;
        }
        int ni = classNameIdx[classIdx];
        return (ni > 0 && ni < utf8.length) ? utf8[ni] : null;
    }

    private static String resolveRefOwner(int refIdx, String[] utf8, int[] refClassIdx, int[] classNameIdx) {
        if (refIdx <= 0 || refIdx >= refClassIdx.length) {
            return null;
        }
        return resolveClassName(refClassIdx[refIdx], utf8, classNameIdx);
    }

    private static String resolveRefName(int refIdx, String[] utf8, int[] refNatIdx, int[] natNameIdx) {
        if (refIdx <= 0 || refIdx >= refNatIdx.length) {
            return null;
        }
        int nat = refNatIdx[refIdx];
        if (nat <= 0 || nat >= natNameIdx.length) {
            return null;
        }
        int ni = natNameIdx[nat];
        return (ni > 0 && ni < utf8.length) ? utf8[ni] : null;
    }

    private static String resolveRefDesc(int refIdx, String[] utf8, int[] refNatIdx, int[] natDescIdx) {
        if (refIdx <= 0 || refIdx >= refNatIdx.length) {
            return null;
        }
        int nat = refNatIdx[refIdx];
        if (nat <= 0 || nat >= natDescIdx.length) {
            return null;
        }
        int di = natDescIdx[nat];
        return (di > 0 && di < utf8.length) ? utf8[di] : null;
    }

    private static int instructionLength(byte[] buf, int codeStart, int pc) {
        int op = buf[codeStart + pc] & 0xFF;
        if (op <= 0x0F || (op >= 0x1A && op <= 0x35) || (op >= 0x3B && op <= 0x83)
                || (op >= 0x85 && op <= 0x98) || (op >= 0xAC && op <= 0xB1)
                || op == 0xBE || op == 0xBF || op == 0xC2 || op == 0xC3) {
            return 1;
        }
        if (op == 0x10 || op == 0x12 || (op >= 0x15 && op <= 0x19)
                || (op >= 0x36 && op <= 0x3A) || op == 0xA9 || op == 0xBC) {
            return 2;
        }
        if (op == 0x11 || op == 0x13 || op == 0x14 || op == 0x84
                || (op >= 0x99 && op <= 0xA8) || (op >= 0xB2 && op <= 0xB8)
                || op == 0xBB || op == 0xBD || op == 0xC0 || op == 0xC1
                || op == 0xC6 || op == 0xC7) {
            return 3;
        }
        if (op == 0xC5) {
            return 4;
        }
        if (op == 0xB9 || op == 0xBA || op == 0xC8 || op == 0xC9) {
            return 5;
        }
        if (op == 0xAA) { // tableswitch 变长指令
            // 4 字节对齐填充
            int pad = (4 - ((pc + 1) & 3)) & 3;
            int base = codeStart + pc + 1 + pad;
            if (base + 12 > buf.length) {
                return -1;
            }
            int low = readS4(buf, base + 4);
            int high = readS4(buf, base + 8);
            long count = (long) high - (long) low + 1L;
            if (count < 0 || count > 1_000_000L) {
                return -1;
            }
            return 1 + pad + 12 + (int) count * 4;
        }
        if (op == 0xAB) { // lookupswitch 变长指令
            // 4 字节对齐填充
            int pad = (4 - ((pc + 1) & 3)) & 3;
            int base = codeStart + pc + 1 + pad;
            if (base + 8 > buf.length) {
                return -1;
            }
            int npairs = readS4(buf, base + 4);
            if (npairs < 0 || npairs > 1_000_000) {
                return -1;
            }
            return 1 + pad + 8 + npairs * 8;
        }
        if (op == 0xC4) { // wide 扩展指令
            // iinc 为 6 字节，其余为 4 字节
            if (codeStart + pc + 1 >= buf.length) {
                return -1;
            }
            int sub = buf[codeStart + pc + 1] & 0xFF;
            return (sub == 0x84) ? 6 : 4;
        }
        return -1;
    }

    private static int readU2(byte[] buf, int off) {
        return ((buf[off] & 0xFF) << 8) | (buf[off + 1] & 0xFF);
    }

    private static void writeU2(byte[] buf, int off, int val) {
        buf[off] = (byte) ((val >>> 8) & 0xFF);
        buf[off + 1] = (byte) (val & 0xFF);
    }

    private static int readS4(byte[] buf, int off) {
        return ((buf[off] & 0xFF) << 24)
                | ((buf[off + 1] & 0xFF) << 16)
                | ((buf[off + 2] & 0xFF) << 8)
                | (buf[off + 3] & 0xFF);
    }

    private static long readU4(byte[] buf, int off) {
        return readS4(buf, off) & 0xFFFFFFFFL;
    }

    private static final class CpAppender {
        private final ByteArrayOutputStream baos = new ByteArrayOutputStream();
        private final DataOutputStream dos = new DataOutputStream(baos);
        private final Map<String, Integer> utf8Cache = new HashMap<>();
        private final Map<String, Integer> classCache = new HashMap<>();
        private final Map<String, Integer> natCache = new HashMap<>();
        private final Map<String, Integer> methodRefCache = new HashMap<>();
        private int nextIdx;

        CpAppender(int startIdx) {
            this.nextIdx = startIdx;
        }

        int addUtf8(String value) throws IOException {
            Integer existing = utf8Cache.get(value);
            if (existing != null) {
                return existing;
            }
            byte[] raw = value.getBytes(StandardCharsets.UTF_8);
            dos.writeByte(1);
            dos.writeShort(raw.length);
            dos.write(raw);
            int idx = nextIdx++;
            utf8Cache.put(value, idx);
            return idx;
        }

        int addClass(String internalName) throws IOException {
            Integer existing = classCache.get(internalName);
            if (existing != null) {
                return existing;
            }
            int nameIdx = addUtf8(internalName);
            dos.writeByte(7);
            dos.writeShort(nameIdx);
            int idx = nextIdx++;
            classCache.put(internalName, idx);
            return idx;
        }

        int addNameAndType(String name, String descriptor) throws IOException {
            String key = name + '\0' + descriptor;
            Integer existing = natCache.get(key);
            if (existing != null) {
                return existing;
            }
            int nameIdx = addUtf8(name);
            int descIdx = addUtf8(descriptor);
            dos.writeByte(12);
            dos.writeShort(nameIdx);
            dos.writeShort(descIdx);
            int idx = nextIdx++;
            natCache.put(key, idx);
            return idx;
        }

        int addMethodRef(String owner, String name, String descriptor) throws IOException {
            String key = owner + '\0' + name + '\0' + descriptor;
            Integer existing = methodRefCache.get(key);
            if (existing != null) {
                return existing;
            }
            int clsIdx = addClass(owner);
            int natIdx = addNameAndType(name, descriptor);
            dos.writeByte(10);
            dos.writeShort(clsIdx);
            dos.writeShort(natIdx);
            int idx = nextIdx++;
            methodRefCache.put(key, idx);
            return idx;
        }

        int nextIndex() {
            return nextIdx;
        }

        byte[] toBytes() {
            return baos.toByteArray();
        }
    }
}
