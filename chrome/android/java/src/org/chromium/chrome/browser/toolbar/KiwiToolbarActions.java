package org.chromium.chrome.browser.toolbar;

import android.app.AlertDialog;
import android.os.Bundle;
import android.view.View;
import android.widget.Toast;
import androidx.appcompat.content.res.AppCompatResources;
import java.util.ArrayList;
import java.util.List;
import org.chromium.chrome.R;
import org.chromium.chrome.browser.AppMenuBridge;
import org.chromium.chrome.browser.ChromeTabbedActivity;
import org.chromium.chrome.browser.app.appmenu.AppMenuPropertiesDelegateImpl;
import org.chromium.chrome.browser.settings.KiwiShortcutSettings;
import org.chromium.chrome.browser.settings.SettingsLauncherImpl;
import org.chromium.chrome.browser.tab.Tab;
import org.chromium.chrome.browser.toolbar.adaptive.AdaptiveToolbarButtonController;
import org.chromium.chrome.browser.toolbar.adaptive.AdaptiveToolbarFeatures.AdaptiveToolbarButtonVariant;
import org.chromium.chrome.browser.toolbar.top.ToolbarPhone;
import org.chromium.content_public.browser.WebContents;

/** The non-segmented Kiwi choices share the normal optional button slot. */
public final class KiwiToolbarActions implements ButtonDataProvider {
  private final ButtonDataImpl data;
  private final boolean webOnly;

  public static void register(ChromeTabbedActivity activity, AdaptiveToolbarButtonController slot) {
    slot.enableKiwiShortcuts(v -> {
      new SettingsLauncherImpl().launchSettingsActivity(activity, KiwiShortcutSettings.class);
      return true;
    });
    new KiwiToolbarActions(activity, slot, AdaptiveToolbarButtonVariant.TRANSLATE,
        R.drawable.ic_translate, R.string.kiwi_action_translate, true);
    new KiwiToolbarActions(activity, slot, AdaptiveToolbarButtonVariant.ADD_TO_BOOKMARKS,
        R.drawable.btn_star, R.string.kiwi_action_bookmark, true);
    new KiwiToolbarActions(activity, slot, AdaptiveToolbarButtonVariant.EXTENSIONS,
        R.drawable.ic_extensions, R.string.main_menu_extensions, false);
    new KiwiToolbarActions(activity, slot, AdaptiveToolbarButtonVariant.HAND,
        R.drawable.btn_toolbar_hand, R.string.kiwi_action_hand, false);
    new KiwiToolbarActions(activity, slot, AdaptiveToolbarButtonVariant.CUSTOM,
        R.drawable.kiwi_custom_action, R.string.kiwi_action_custom, true);
  }

  private KiwiToolbarActions(ChromeTabbedActivity activity, AdaptiveToolbarButtonController slot,
      int variant, int icon, int title, boolean webOnly) {
    this.webOnly = webOnly;
    data = new ButtonDataImpl(false, AppCompatResources.getDrawable(activity, icon),
        view -> invoke(activity, variant), title, true, null, true, variant);
    slot.addButtonVariant(variant, this);
  }

  @Override
  public ButtonData get(Tab tab) {
    boolean visible = tab != null && !tab.isClosing();
    if (visible && webOnly) {
      String scheme = tab.getUrl() == null ? "" : tab.getUrl().getScheme();
      visible = ("https".equals(scheme) || "http".equals(scheme)) && tab.getWebContents() != null;
    }
    data.setCanShow(visible);
    return data;
  }

  private static void invoke(ChromeTabbedActivity activity, int variant) {
    Tab tab = activity.getActivityTab();
    if (tab == null || tab.isClosing() || activity.isFinishing()) return;
    switch (variant) {
      case AdaptiveToolbarButtonVariant.TRANSLATE:
        activity.onMenuOrKeyboardAction(R.id.translate_id, false);
        break;
      case AdaptiveToolbarButtonVariant.ADD_TO_BOOKMARKS:
        activity.onMenuOrKeyboardAction(R.id.add_bookmark_menu_id, false);
        break;
      case AdaptiveToolbarButtonVariant.HAND:
        View toolbar = activity.findViewById(R.id.toolbar);
        if (toolbar instanceof ToolbarPhone) {
          ((ToolbarPhone) toolbar).openOverscroll();
        } else {
          View content = tab.getView();
          if (content == null) return;
          float y = content.getTranslationY() > 0 ? 0 : content.getHeight() * 0.42f;
          content.animate().translationY(y).setDuration(500).start();
        }
        break;
      case AdaptiveToolbarButtonVariant.EXTENSIONS:
        extensions(activity, tab);
        break;
      case AdaptiveToolbarButtonVariant.CUSTOM:
        if (!AppMenuBridge.runUserAction(tab, KiwiShortcutSettings.selectedScript())) {
          Toast.makeText(activity, R.string.kiwi_action_web_only, Toast.LENGTH_SHORT).show();
        }
        break;
      default:
        break;
    }
  }

  private static void extensions(ChromeTabbedActivity activity, Tab tab) {
    WebContents contents = tab.getWebContents();
    List<String> names = new ArrayList<>();
    List<String> ids = new ArrayList<>();
    for (String action : AppMenuBridge.getRunningExtensions(contents).split("\u001f")) {
      int separator = action.lastIndexOf('\u001e');
      if (separator <= 0 || !action.substring(separator + 1).matches("[a-p]{32}")) continue;
      names.add(action.substring(0, separator));
      ids.add(action.substring(separator + 1));
    }
    if (ids.isEmpty()) {
      activity.onMenuOrKeyboardAction(R.id.extensions_id, false);
      return;
    }
    names.add(activity.getString(R.string.kiwi_manage_extensions));
    new AlertDialog.Builder(activity)
        .setTitle(R.string.main_menu_extensions)
        .setItems(names.toArray(new String[0]), (dialog, index) -> {
          if (activity.getActivityTab() != tab || tab.isClosing()
              || tab.getWebContents() != contents || contents.isDestroyed()) return;
          if (index == ids.size()) {
            activity.onMenuOrKeyboardAction(R.id.extensions_id, false);
            return;
          }
          Bundle item = new Bundle();
          item.putString(AppMenuPropertiesDelegateImpl.EXTENSION_ID_KEY, ids.get(index));
          activity.onOptionsItemSelected(R.id.extensions_id, item);
        })
        .show();
  }

  // Tab changes are observed by the slot. There are no independent subscriptions.
  @Override
  public void addObserver(ButtonDataObserver observer) {}

  @Override
  public void removeObserver(ButtonDataObserver observer) {}

  @Override
  public void destroy() {}
}
