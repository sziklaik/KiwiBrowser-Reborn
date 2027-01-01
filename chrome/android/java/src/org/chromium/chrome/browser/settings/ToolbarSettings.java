package org.chromium.chrome.browser.settings;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.os.Bundle;
import androidx.preference.PreferenceFragmentCompat;
import androidx.preference.TwoStatePreference;
import org.chromium.base.ContextUtils;
import org.chromium.chrome.R;
import org.chromium.chrome.browser.ApplicationLifetime;
import org.chromium.chrome.browser.util.ChromeAccessibilityUtil;
import org.chromium.components.browser_ui.settings.SettingsUtils;

/** Configures the toolbar and prompts for a restart when its layout changes. */
public final class ToolbarSettings extends PreferenceFragmentCompat {
  @Override
  public void onCreatePreferences(Bundle state, String rootKey) {
    requireActivity().setTitle(R.string.preferences_toolbar);
    SettingsUtils.addPreferencesFromResource(this, R.xml.toolbar_preferences);
    bind("keep_address_bar_content", false, false);
    bindToolbarVisibility();
    bind("tabswitcher_opens_contextual_menu", false, false);
    bind("up_swipe_mode_enabled", false, false);
    bind("enable_voice_search", false, false);
    bind("enable_bottom_toolbar", false, true);
    bind("enable_overscroll_button", true, true);
    if (TabSwitcherSettings.prefersDesktopTabStrip()) {
      TwoStatePreference bottom = findPreference("enable_bottom_toolbar");
      bottom.setEnabled(false);
      bottom.setSummary(R.string.kiwi_tabs_bottom_hint);
      findPreference("enable_overscroll_button").setEnabled(false);
    }
  }

  private void bindToolbarVisibility() {
    TwoStatePreference preference = findPreference("keep_toolbar_visible");
    SharedPreferences prefs = ContextUtils.getAppSharedPreferences();
    String key = "keep_toolbar_visible_configuration";
    String current = prefs.getString(key, "unknown");
    preference.setChecked(
        "unknown".equals(current)
            ? ChromeAccessibilityUtil.get().isAccessibilityEnabled()
            : "on".equals(current));
    preference.setOnPreferenceChangeListener(
        (item, value) -> {
          prefs.edit().putString(key, (Boolean) value ? "on" : "off").apply();
          return true;
        });
  }

  private void bind(String key, boolean defaultValue, boolean restart) {
    TwoStatePreference preference = findPreference(key);
    SharedPreferences prefs = ContextUtils.getAppSharedPreferences();
    preference.setChecked(prefs.getBoolean(key, defaultValue));
    preference.setOnPreferenceChangeListener(
        (item, value) -> {
          prefs.edit().putBoolean(key, (Boolean) value).apply();
          if (restart) {
            AskForRelaunch(getActivity());
          }
          return true;
        });
  }

  /** Shared restart dialog called by Kiwi's tab switcher and night mode preferences. */
  public static void AskForRelaunch(Activity activity) {
    if (activity == null || activity.isFinishing() || activity.isDestroyed()) {
      return;
    }
    new AlertDialog.Builder(activity)
        .setMessage(R.string.preferences_restart_is_needed)
        .setPositiveButton(
            R.string.preferences_restart_now,
            (dialog, which) -> ApplicationLifetime.terminate(true))
        .setNegativeButton(R.string.preferences_restart_later, null)
        .show();
  }
}
