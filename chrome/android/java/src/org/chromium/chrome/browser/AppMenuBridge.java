package org.chromium.chrome.browser;

import org.chromium.base.annotations.NativeMethods;
import org.chromium.chrome.browser.profiles.Profile;
import org.chromium.content_public.browser.WebContents;

/** The native side always checks the active tab and its actual browser context. */
public final class AppMenuBridge {
    private AppMenuBridge() {}

    public static String getRunningExtensions(WebContents tab) {
        return tab == null || tab.isDestroyed() ? "" : AppMenuBridgeJni.get().listActions(tab);
    }

    public static String runAction(WebContents tab, String extensionId) {
        if (tab == null || tab.isDestroyed()) return "";
        return AppMenuBridgeJni.get().runAction(tab, extensionId);
    }

    public static boolean isProxyEnabled(Profile profile) {
        return profile != null && AppMenuBridgeJni.get().hasUserProxy(profile);
    }

    public static void disableProxy(Profile profile) {
        if (profile != null) AppMenuBridgeJni.get().clearUserProxy(profile);
    }

    @NativeMethods
    interface Natives {
        String listActions(WebContents tab);
        String runAction(WebContents tab, String extensionId);
        String localFrontend(WebContents tab);
        boolean hasUserProxy(Profile profile);
        void clearUserProxy(Profile profile);
    }
}
