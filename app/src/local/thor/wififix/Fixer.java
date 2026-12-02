package local.thor.wififix;

import android.content.Context;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;

/** Prépare les fichiers puis lance fix.sh en root. */
final class Fixer {
    private Fixer() {}

    static final String TAG = "ThorWifiFix";

    static String run(Context ctx, String mode) {
        try {
            Context de = ctx.createDeviceProtectedStorageContext();
            File dir = de.getFilesDir();
            if (!dir.isDirectory() && !dir.mkdirs()) return "Dossier de l'appli inaccessible";
            File sh = new File(dir, "fix.sh");
            copyAsset(ctx, "fix.sh", sh);
            File jar = new File(dir, "service-wifi-fixed.jar");
            String err = Patcher.ensure(jar);
            if (err != null && ("boot".equals(mode) || "apply".equals(mode))) {
                Log.w(TAG, mode + " : " + err);
                return err;
            }
            File outFile = new File(dir, "out.txt");
            outFile.delete();
            String out = Root.exec("/system/bin/sh " + sh.getAbsolutePath() + " " + mode + " " + dir.getAbsolutePath());
            Log.i(TAG, mode + " -> " + out.trim());
            if (outFile.exists()) {
                try {
                    out = new String(Patcher.readAll(outFile), java.nio.charset.StandardCharsets.UTF_8);
                } catch (Exception e) {
                    Log.w(TAG, "out.txt illisible", e);
                }
            }
            return (err != null ? err + "\n" : "") + out;
        } catch (Throwable t) {
            Log.e(TAG, mode + " : erreur", t);
            return "Erreur : " + t;
        }
    }

    private static void copyAsset(Context ctx, String name, File dst) throws Exception {
        File tmp = new File(dst.getPath() + ".tmp");
        try (InputStream in = ctx.getAssets().open(name); OutputStream out = new FileOutputStream(tmp)) {
            byte[] buf = new byte[8192];
            int r;
            while ((r = in.read(buf)) > 0) out.write(buf, 0, r);
        }
        if (!tmp.renameTo(dst)) throw new java.io.IOException("copie de " + name + " impossible");
    }
}
