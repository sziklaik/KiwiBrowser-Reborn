package org.chromium.chrome.browser;

import android.content.SharedPreferences;
import org.chromium.base.ContextUtils;
import org.chromium.base.annotations.NativeMethods;
import org.chromium.chrome.browser.profiles.Profile;
import org.chromium.chrome.browser.tab.Tab;
import org.chromium.content_public.browser.WebContents;

/** The native side always checks the active tab and its actual browser context. */
public final class AppMenuBridge {
  private AppMenuBridge() {}

  private static WebContents page(Tab tab) {
    if (tab == null || tab.isClosing() || tab.isNativePage() || tab.getUrl() == null) return null;
    String scheme = tab.getUrl().getScheme();
    if (!"https".equals(scheme) && !"http".equals(scheme)) return null;
    WebContents contents = tab.getWebContents();
    return contents == null || contents.isDestroyed() ? null : contents;
  }

  public static void applyPagePreferences(Tab tab) {
    WebContents contents = page(tab);
    if (contents == null) return;
    SharedPreferences prefs = ContextUtils.getAppSharedPreferences();
    AppMenuBridgeJni.get().applyPagePreferences(
        contents, prefs.getBoolean("text_rewrap", false), prefs.getBoolean("avoid_amp_websites", true));
  }

  public static boolean runUserAction(Tab tab, String script) {
    WebContents contents = page(tab);
    return contents != null && script != null && !script.isEmpty()
        && AppMenuBridgeJni.get().runUserAction(contents, script);
  }

  public static String getRunningExtensions(WebContents tab) {
    return tab == null || tab.isDestroyed() ? "" : AppMenuBridgeJni.get().listActions(tab);
  }

  public static String runAction(WebContents tab, String extensionId) {
    if (tab == null || tab.isDestroyed()) {
      return "";
    }
    return AppMenuBridgeJni.get().runAction(tab, extensionId);
  }

  public static boolean isProxyEnabled(Profile profile) {
    return profile != null && AppMenuBridgeJni.get().hasUserProxy(profile);
  }

  public static void disableProxy(Profile profile) {
    if (profile != null) {
      AppMenuBridgeJni.get().clearUserProxy(profile);
    }
  }

  @NativeMethods
  interface Natives {
    void applyPagePreferences(WebContents tab, boolean rewrap, boolean avoidAmp);

    boolean runUserAction(WebContents tab, String script);

    String listActions(WebContents tab);

    String runAction(WebContents tab, String extensionId);

    String localFrontend(WebContents tab);

    boolean hasUserProxy(Profile profile);

    void clearUserProxy(Profile profile);
  }
}
