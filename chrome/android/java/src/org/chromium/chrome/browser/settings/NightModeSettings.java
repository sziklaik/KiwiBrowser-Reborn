package org.chromium.chrome.browser.settings;

import android.os.Bundle;

import androidx.preference.PreferenceFragmentCompat;

import org.chromium.chrome.R;
import org.chromium.components.browser_ui.settings.SettingsUtils;

/** Hosts Kiwi's existing night mode picker. */
public final class NightModeSettings extends PreferenceFragmentCompat {
    @Override
    public void onCreatePreferences(Bundle savedInstanceState, String rootKey) {
        requireActivity().setTitle(R.string.preferences_nightmode);
        SettingsUtils.addPreferencesFromResource(this, R.xml.nightmode_preferences);
        RadioButtonGroupNightModePreference picker = findPreference("nightmode_radio_group");
        picker.setActivity(requireActivity());
    }

    @Override
    public void onDestroy() {
        RadioButtonGroupNightModePreference picker = findPreference("nightmode_radio_group");
        if (picker != null) picker.setActivity(null);
        super.onDestroy();
    }
}
