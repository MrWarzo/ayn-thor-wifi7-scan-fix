package local.thor.wififix;

import android.app.Activity;
import android.graphics.Typeface;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** Écran simple : état du correctif et quelques boutons. */
public class MainActivity extends Activity {
    private TextView status;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        int pad = (int) (16 * getResources().getDisplayMetrics().density);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, pad, pad, pad);

        TextView title = new TextView(this);
        title.setText("Thor Wi-Fi Fix");
        title.setTextSize(22);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView info = new TextView(this);
        info.setText("Corrige le bug AYN de la liste Wi-Fi vide (boucle infinie sur les réseaux Wi-Fi 7). "
                + "Mode à la demande (par défaut) : au démarrage le correctif est préparé sans relance ; "
                + "si le bug apparaît, Android est relancé (environ 15 s) dès que l'écran se met en veille, "
                + "ou tout de suite via la notification. Mode préventif : relance à chaque démarrage. "
                + "Rien n'est modifié sur le système : désinstaller l'appli puis redémarrer remet tout d'origine.");
        info.setPadding(0, pad / 2, 0, pad / 2);
        root.addView(info);

        addButton(root, "Actualiser l'état", "status");
        addButton(root, "Réparer maintenant (relance Android)", "apply");
        addButton(root, "Remettre les écrans dans l'ordre (relance Android)", "restart");
        addButton(root, "Mode à la demande (relance seulement si bug)", "set_lazy");
        addButton(root, "Mode préventif (relance à chaque démarrage)", "set_eager");
        addButton(root, "Désactiver au démarrage", "disable");
        addButton(root, "Réactiver au démarrage", "enable");

        status = new TextView(this);
        status.setTypeface(Typeface.MONOSPACE);
        status.setTextSize(12);
        status.setPadding(0, pad, 0, 0);
        root.addView(status);

        ScrollView sv = new ScrollView(this);
        sv.addView(root);
        setContentView(sv);

        // Crée le canal de notification (Android propose alors d'autoriser les notifications de l'appli)
        BugReceiver.createChannel(this);

        String action = getIntent().getStringExtra("action");
        run(action != null ? action : "status");
    }

    @Override
    protected void onNewIntent(android.content.Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        String action = intent.getStringExtra("action");
        if (action != null) run(action);
    }

    private void addButton(LinearLayout root, String label, final String mode) {
        Button bt = new Button(this);
        bt.setText(label);
        bt.setAllCaps(false);
        bt.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                run(mode);
            }
        });
        root.addView(bt);
    }

    private void run(final String mode) {
        status.setText("...");
        new Thread(new Runnable() {
            @Override
            public void run() {
                final String out = Fixer.run(getApplicationContext(), mode);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        status.setText(out);
                    }
                });
            }
        }).start();
    }
}
