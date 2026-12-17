package com.lukefaez.radiin;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/**
 * An invisible activity for what only an Activity may do: file pickers,
 * permission prompts, and notification taps that open panes. Not exported.
 */
public final class RelayActivity extends Activity {
    static final String OP = "op", TARGET = "target", CALLBACK = "callback", TYPE = "type", SAVE = "save";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (state != null) return; // recreated while a picker or prompt is up

        Intent in = getIntent();
        String op = String.valueOf(in.getStringExtra(OP));
        switch (op) {
            case "tap":
                tap(String.valueOf(in.getStringExtra(TARGET)));
                finish();
                break;
            case "pick": {
                String save = in.getStringExtra(SAVE);
                Intent pick = new Intent(save == null ? Intent.ACTION_OPEN_DOCUMENT : Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(in.getStringExtra(TYPE));
                if (save != null) pick.putExtra(Intent.EXTRA_TITLE, save);
                startActivityForResult(pick, 1);
                break;
            }
            case "permission":
                requestPermissions(new String[] {in.getStringExtra(TARGET)}, 2);
                break;
            default:
                finish();
        }
    }

    private static void tap(String target) {
        if (target.startsWith("cmd:")) {
            Vm.send("command", target.substring(4));
        } else if (target.startsWith("cb:")) {
            try {
                Vm.send("callback", Integer.parseInt(target.substring(3)));
            } catch (NumberFormatException ignored) {
                // a stale or malformed notification; nothing to run
            }
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        String uri = result == RESULT_OK && data != null && data.getData() != null ? data.getData().toString() : null;
        int callback = getIntent().getIntExtra(CALLBACK, 0);
        finish();
        Vm.send("callback", callback, uri);
    }

    @Override
    public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(request, permissions, results);
        finish();
    }
}
