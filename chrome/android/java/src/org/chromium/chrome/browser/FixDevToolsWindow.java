package org.chromium.chrome.browser;

import android.content.Context;
import org.chromium.chrome.R;
import org.chromium.chrome.browser.tab.TabLaunchType;
import org.chromium.chrome.browser.tabmodel.TabCreator;
import org.chromium.content_public.browser.WebContents;
import org.chromium.ui.widget.Toast;

/** Open only the bundled inspector. Never enable a debugging socket from a page load. */
public final class FixDevToolsWindow {
  private FixDevToolsWindow() {}

  /** Opens the local frontend when available or explains how to debug remotely. */
  public static void open(Context context, WebContents tab, TabCreator creator) {
    if (tab == null || tab.isDestroyed()) {
      return;
    }
    String frontend = AppMenuBridgeJni.get().localFrontend(tab);
    if (!frontend.isEmpty()) {
      creator.launchUrl(frontend, TabLaunchType.FROM_CHROME_UI);
    } else {
      Toast.makeText(context, R.string.reborn_remote_devtools, Toast.LENGTH_LONG).show();
    }
  }
}
