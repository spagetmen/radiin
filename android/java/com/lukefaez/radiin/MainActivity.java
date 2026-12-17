package com.lukefaez.radiin;

/** The exported launcher entry. Ignores whatever Intent it was started with. */
public final class MainActivity extends PaneActivity {
    @Override
    String paneName() {
        return "settings";
    }
}
