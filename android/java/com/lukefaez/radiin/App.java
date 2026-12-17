package com.lukefaez.radiin;

import android.app.Application;
import android.content.res.Configuration;
import android.hardware.input.InputManager;

public final class App extends Application {
    private static App instance;

    static App get() {
        return instance;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;
        Vm.boot(this);

        InputManager.InputDeviceListener listener = new InputManager.InputDeviceListener() {
            @Override public void onInputDeviceAdded(int id) { Pads.devicesChanged(); }
            @Override public void onInputDeviceRemoved(int id) { Pads.devicesChanged(); }
            @Override public void onInputDeviceChanged(int id) { Pads.devicesChanged(); }
        };
        getSystemService(InputManager.class).registerInputDeviceListener(listener, Vm.MAIN);
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        Vm.send("screen", Host.screenInfo(false));
    }
}
