package local.thor.wififix;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.zip.Adler32;
import java.util.zip.CRC32;

/**
 * Fabrique, sur la console, le service-wifi.jar corrigé à partir de l'original du firmware 377.
 * Même patch que tools/patch_wifi_jar.py : un sous-élément Multi-Link de longueur 0 fait sortir
 * de la boucle (comme le correctif Android 14) au lieu de boucler à l'infini.
 */
final class Patcher {
    private Patcher() {}

    static final String SYSJAR = "/system/apex/com.android.wifi/javalib/service-wifi.jar";
    static final String ORIG_SHA = "69884bb5f83314f50a5b3fd41bf5119f07969c5a7c48c97b78dde9757f811b90";
    static final String FIX_SHA = "1d5f8af698a49857772731acae950e5c00cafa8a3ccfc2c3804b02e5f498a4f9";

    private static final int DEX_START = 44;            // classes.dex : 1re entrée, non compressée (30 + 11 + 3 extra)
    private static final int DEX_SIZE = 4717944;
    private static final int PATCH_OFF = 0x20df0a;      // unité 0x0b de parseLinkInfoField
    private static final int[] ORIG = {0x00d5, 0x00ff, 0x8154, 0x002c, 0x02d8, 0x0109, 0x0148, 0x0201,
            0x11d5, 0x00ff, 0x8254, 0x002c, 0x2221, 0x0390, 0x0109, 0x0412, 0x3235, 0x0003, 0x040f,
            0x0038, 0x0004, 0x3901, 0xdf28};
    private static final int[] NEW = {0x8154, 0x002c, 0x02d8, 0x0109, 0x0148, 0x0201, 0x11d5, 0x00ff,
            0x8254, 0x002c, 0x2221, 0x0390, 0x0109, 0x0412, 0x3235, 0x0003, 0x040f, 0x10b2, 0x0000,
            0x0038, 0x0004, 0x3901, 0xdf28};

    /** Renvoie null si le jar corrigé est prêt dans out, sinon un message d'erreur. */
    static String ensure(File out) throws Exception {
        if (out.exists() && FIX_SHA.equals(sha256(readAll(out)))) return null;
        byte[] jar = readAll(new File(SYSJAR));
        String sysSha = sha256(jar);
        if (FIX_SHA.equals(sysSha)) {
            // correctif déjà monté (il se voit aussi sous /system/apex) : on garde une copie telle quelle
            write(out, jar);
            return null;
        }
        if (!ORIG_SHA.equals(sysSha)) return "Firmware non pris en charge (fichier Wi-Fi différent du 377)";

        int p = DEX_START + PATCH_OFF;
        for (int i = 0; i < ORIG.length; i++) {
            if (u16(jar, p + 2 * i) != ORIG[i]) return "Bytecode inattendu, patch annulé";
        }
        for (int i = 0; i < NEW.length; i++) {
            jar[p + 2 * i] = (byte) NEW[i];
            jar[p + 2 * i + 1] = (byte) (NEW[i] >> 8);
        }
        // SHA-1 (octets 32..fin) puis Adler-32 (octets 12..fin) de l'en-tête dex
        MessageDigest sha1 = MessageDigest.getInstance("SHA-1");
        sha1.update(jar, DEX_START + 32, DEX_SIZE - 32);
        System.arraycopy(sha1.digest(), 0, jar, DEX_START + 12, 20);
        Adler32 ad = new Adler32();
        ad.update(jar, DEX_START + 12, DEX_SIZE - 12);
        put32(jar, DEX_START + 8, (int) ad.getValue());
        // CRC32 de l'entrée zip : en-tête local + répertoire central
        CRC32 crc = new CRC32();
        crc.update(jar, DEX_START, DEX_SIZE);
        int c = (int) crc.getValue();
        put32(jar, 14, c);
        int eocd = -1;
        for (int i = jar.length - 22; i >= 0; i--) {
            if (u32(jar, i) == 0x06054b50) { eocd = i; break; }
        }
        if (eocd < 0) return "Jar invalide (EOCD)";
        int cd = u32(jar, eocd + 16);
        if (u32(jar, cd) != 0x02014b50 || u16(jar, cd + 28) != 11) return "Jar invalide (répertoire central)";
        put32(jar, cd + 16, c);

        if (!FIX_SHA.equals(sha256(jar))) return "Résultat du patch inattendu";
        write(out, jar);
        return null;
    }

    private static void write(File out, byte[] data) throws IOException {
        File tmp = new File(out.getPath() + ".tmp");
        try (FileOutputStream fo = new FileOutputStream(tmp)) {
            fo.write(data);
        }
        if (!tmp.renameTo(out)) throw new IOException("renommage impossible");
    }

    static byte[] readAll(File f) throws IOException {
        byte[] b = new byte[(int) f.length()];
        try (InputStream in = new FileInputStream(f)) {
            int n = 0;
            while (n < b.length) {
                int r = in.read(b, n, b.length - n);
                if (r < 0) break;
                n += r;
            }
            if (n != b.length) throw new IOException("lecture incomplète");
        }
        return b;
    }

    static String sha256(byte[] b) throws Exception {
        byte[] d = MessageDigest.getInstance("SHA-256").digest(b);
        StringBuilder sb = new StringBuilder();
        for (byte x : d) sb.append(String.format("%02x", x));
        return sb.toString();
    }

    private static int u16(byte[] b, int o) { return (b[o] & 0xff) | ((b[o + 1] & 0xff) << 8); }
    private static int u32(byte[] b, int o) { return u16(b, o) | (u16(b, o + 2) << 16); }
    private static void put32(byte[] b, int o, int v) {
        b[o] = (byte) v; b[o + 1] = (byte) (v >> 8); b[o + 2] = (byte) (v >> 16); b[o + 3] = (byte) (v >> 24);
    }
}
