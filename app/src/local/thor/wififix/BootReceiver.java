package local.thor.wififix;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Au démarrage : applique le correctif (une seule fois par démarrage, géré par fix.sh). */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        final PendingResult pr = goAsync();
        final Context app = context.getApplicationContext();
        new Thread(new Runnable() {
            @Override
            public void run() {
                try {
                    Fixer.run(app, "boot");
                } finally {
                    pr.finish();
                }
            }
        }).start();
    }
}
