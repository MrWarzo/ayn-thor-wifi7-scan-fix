package local.thor.wififix;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Appelé par la surveillance root (am broadcast, récepteur non exporté) quand le bug apparaît écran allumé :
 * notification qui lance la réparation quand on la touche.
 */
public class BugReceiver extends BroadcastReceiver {
    static final String CHANNEL = "bug";

    static void createChannel(Context c) {
        NotificationManager nm = c.getSystemService(NotificationManager.class);
        NotificationChannel ch = new NotificationChannel(CHANNEL, "Bug Wi-Fi détecté", NotificationManager.IMPORTANCE_HIGH);
        ch.setDescription("Prévient quand le bug Wi-Fi AYN apparaît et propose de réparer");
        nm.createNotificationChannel(ch);
    }

    @Override
    public void onReceive(Context c, Intent intent) {
        createChannel(c);
        Intent open = new Intent(c, MainActivity.class)
                .putExtra("action", "apply")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        PendingIntent pi = PendingIntent.getActivity(c, 0, open,
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        String text = "La liste des réseaux Wi-Fi est bloquée. Réparation automatique à la prochaine mise en veille, "
                + "ou touche ici pour réparer maintenant (Android se relance, environ 15 s).";
        Notification n = new Notification.Builder(c, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_warning)
                .setContentTitle("Bug Wi-Fi AYN détecté")
                .setContentText("Touche ici pour réparer maintenant")
                .setStyle(new Notification.BigTextStyle().bigText(text))
                .setContentIntent(pi)
                .setAutoCancel(true)
                .build();
        c.getSystemService(NotificationManager.class).notify(1, n);
    }
}
