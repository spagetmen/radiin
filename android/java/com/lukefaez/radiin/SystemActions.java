package com.lukefaez.radiin;

import android.accessibilityservice.AccessibilityService;
import android.view.accessibility.AccessibilityEvent;

/** Optional helper for global actions only. It cannot read the screen and gets no events. */
public final class SystemActions extends AccessibilityService {
    static SystemActions live;

    @Override
    protected void onServiceConnected() {
        live = this;
    }

    @Override
    public void onDestroy() {
        if (live == this) live = null;
        super.onDestroy();
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {}

    @Override
    public void onInterrupt() {}

    static boolean run(String name) {
        if (live == null) throw new IllegalStateException("enable the Radiin accessibility helper in Settings first");
        int action;
        switch (name) {
            case "back": action = GLOBAL_ACTION_BACK; break;
            case "home": action = GLOBAL_ACTION_HOME; break;
            case "recents": action = GLOBAL_ACTION_RECENTS; break;
            case "notifications": action = GLOBAL_ACTION_NOTIFICATIONS; break;
            case "quick-settings": action = GLOBAL_ACTION_QUICK_SETTINGS; break;
            case "screenshot": action = GLOBAL_ACTION_TAKE_SCREENSHOT; break;
            case "lock-screen": action = GLOBAL_ACTION_LOCK_SCREEN; break;
            default: throw new IllegalArgumentException("no system action " + name);
        }
        return live.performGlobalAction(action);
    }
}
