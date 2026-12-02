package local.thor.wififix;

import android.os.IBinder;
import android.os.Parcel;

import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;

/** Exécute une commande en root via le service AYN "PServerBinder" (firmware d'usine, sans Magisk). */
final class Root {
    private Root() {}

    static String exec(String cmd) throws Exception {
        Class<?> sm = Class.forName("android.os.ServiceManager");
        Method get = sm.getMethod("getService", String.class);
        IBinder b = (IBinder) get.invoke(null, "PServerBinder");
        if (b == null) throw new IllegalStateException("Service root AYN introuvable");
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeStringArray(new String[] {cmd, "0"});
            if (!b.transact(0, data, reply, 0)) throw new IllegalStateException("Transaction AYN refusée");
            byte[] out = reply.createByteArray();
            return out == null ? "" : new String(out, StandardCharsets.UTF_8);
        } finally {
            data.recycle();
            reply.recycle();
        }
    }
}
