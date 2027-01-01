// Copyright 2015 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.settings;

import android.os.Bundle;
import androidx.preference.PreferenceFragmentCompat;
import org.chromium.base.ContextUtils;
import org.chromium.base.metrics.RecordUserAction;
import org.chromium.chrome.R;
import org.chromium.components.browser_ui.settings.SettingsUtils;

/** The layout of tab controls is independent of the desktop site user agent. */
public class TabSwitcherSettings extends PreferenceFragmentCompat {
    public static boolean prefersDesktopTabStrip() {
        return "desktop".equals(ContextUtils.getAppSharedPreferences().getString(
                "active_tabswitcher", "default"));
    }

    @Override
    public void onCreatePreferences(Bundle savedInstanceState, String rootKey) {
        requireActivity().setTitle(R.string.preferences_tabswitcher);
        SettingsUtils.addPreferencesFromResource(this, R.xml.tabswitcher_preferences);
        RadioButtonGroupTabSwitcherPreference buttons = findPreference("tabswitcher_radio_group");
        buttons.setActivity(requireActivity());
        RecordUserAction.record("Settings.TabSwitcher.Opened");
    }
}
