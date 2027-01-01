package org.chromium.chrome.browser.settings;

import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.text.InputFilter;
import android.text.InputType;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.preference.CheckBoxPreference;
import androidx.preference.Preference;
import androidx.preference.PreferenceCategory;
import androidx.preference.PreferenceFragmentCompat;
import androidx.preference.PreferenceScreen;
import androidx.preference.SwitchPreferenceCompat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import org.chromium.base.ContextUtils;
import org.chromium.chrome.R;
import org.chromium.chrome.browser.toolbar.adaptive.AdaptiveToolbarFeatures.AdaptiveToolbarButtonVariant;
import org.chromium.chrome.browser.toolbar.adaptive.AdaptiveToolbarPrefs;

/** Kiwi toolbar actions, independent of Chromium's optional segmentation service. */
public final class KiwiShortcutSettings extends PreferenceFragmentCompat {
  private static final String PREFIX = "custom_action_";
  private static final String ACTIVE = "active_button";
  private final List<CheckBoxPreference> choices = new ArrayList<>();
  private final List<String> names = new ArrayList<>();
  private SharedPreferences prefs;
  private PreferenceCategory actions;
  private boolean enabled;
  private AlertDialog editor;

  public static String selectedScript() {
    SharedPreferences p = ContextUtils.getAppSharedPreferences();
    String key = p.getString(ACTIVE, "");
    return key.startsWith(PREFIX) ? p.getString(key, "") : "";
  }

  @Override
  public void onCreatePreferences(Bundle state, String rootKey) {
    requireActivity().setTitle(R.string.toolbar_shortcut);
    prefs = ContextUtils.getAppSharedPreferences();
    populate();
  }

  private void populate() {
    choices.clear();
    names.clear();
    PreferenceScreen screen = getPreferenceManager().createPreferenceScreen(requireContext());
    setPreferenceScreen(screen);
    enabled = AdaptiveToolbarPrefs.isCustomizationPreferenceEnabled();
    SwitchPreferenceCompat toggle = new SwitchPreferenceCompat(requireContext());
    toggle.setKey("toolbar_shortcut_switch");
    toggle.setPersistent(false);
    toggle.setTitle(R.string.toolbar_shortcut);
    toggle.setChecked(enabled);
    toggle.setOnPreferenceChangeListener(
        (pref, value) -> {
          enabled = (boolean) value;
          AdaptiveToolbarPrefs.saveToolbarSettingsToggleState(enabled);
          updateEnabled();
          return true;
        });
    screen.addPreference(toggle);
    option(AdaptiveToolbarButtonVariant.AUTO,
        R.string.adaptive_toolbar_button_preference_based_on_your_usage, "auto");
    option(AdaptiveToolbarButtonVariant.NEW_TAB,
        R.string.adaptive_toolbar_button_preference_new_tab, "new_tab");
    option(AdaptiveToolbarButtonVariant.SHARE,
        R.string.adaptive_toolbar_button_preference_share, "share");
    option(AdaptiveToolbarButtonVariant.VOICE,
        R.string.adaptive_toolbar_button_preference_voice_search, "voice");
    option(AdaptiveToolbarButtonVariant.TRANSLATE, R.string.kiwi_action_translate, "translate");
    option(AdaptiveToolbarButtonVariant.ADD_TO_BOOKMARKS,
        R.string.kiwi_action_bookmark, "add_to_bookmarks");
    option(AdaptiveToolbarButtonVariant.EXTENSIONS, R.string.main_menu_extensions, "extensions");
    option(AdaptiveToolbarButtonVariant.HAND, R.string.kiwi_action_hand, "hand");

    actions = new PreferenceCategory(requireContext());
    actions.setTitle(R.string.kiwi_action_custom);
    screen.addPreference(actions);
    for (Map.Entry<String, ?> entry : prefs.getAll().entrySet()) {
      if (entry.getKey().startsWith(PREFIX) && entry.getValue() instanceof String) {
        names.add(entry.getKey().substring(PREFIX.length()));
      }
    }
    Collections.sort(names, String.CASE_INSENSITIVE_ORDER);
    for (String name : names) {
      choice(AdaptiveToolbarButtonVariant.CUSTOM, name, PREFIX + name);
    }
    command(R.string.kiwi_action_create, () -> edit(null));
    if (!names.isEmpty()) {
      command(R.string.kiwi_action_manage, this::manage);
    }
    updateEnabled();
  }

  private void command(int title, Runnable run) {
    Preference p = new Preference(requireContext());
    p.setTitle(title);
    p.setOnPreferenceClickListener(
        item -> {
          run.run();
          return true;
        });
    actions.addPreference(p);
  }

  private void option(int variant, int label, String key) {
    choice(variant, getString(label), key);
  }

  private void choice(int variant, String label, String key) {
    CheckBoxPreference p = new CheckBoxPreference(requireContext());
    p.setPersistent(false);
    p.setKey(key);
    p.setWidgetLayoutResource(R.layout.kiwi_shortcut_radio);
    p.setTitle(label);
    if ("voice".equals(key) && !prefs.getBoolean("enable_voice_search", false)) {
      p.setSummary(R.string.kiwi_voice_hint);
    }
    boolean custom = variant == AdaptiveToolbarButtonVariant.CUSTOM;
    p.setChecked(variant == AdaptiveToolbarPrefs.getCustomizationSetting()
        && (!custom || key.equals(prefs.getString(ACTIVE, ""))));
    p.setOnPreferenceChangeListener(
        (item, value) -> {
          if (!(boolean) value) return false;
          select(variant, key);
          for (CheckBoxPreference other : choices) other.setChecked(other == p);
          return true;
        });
    choices.add(p);
    if (custom) {
      actions.addPreference(p);
    } else {
      getPreferenceScreen().addPreference(p);
    }
  }

  private void select(int variant, String key) {
    prefs.edit().putString(ACTIVE, key).apply();
    AdaptiveToolbarPrefs.saveToolbarButtonManualOverride(variant);
  }

  private void updateEnabled() {
    for (CheckBoxPreference p : choices) {
      p.setEnabled(enabled && (!"voice".equals(p.getKey())
          || prefs.getBoolean("enable_voice_search", false)));
    }
    actions.setEnabled(enabled);
  }

  private void manage() {
    String[] titles = names.toArray(new String[0]);
    editor = new AlertDialog.Builder(requireContext())
        .setTitle(R.string.kiwi_action_manage)
        .setItems(titles, (dialog, index) -> edit(titles[index]))
        .setNegativeButton(android.R.string.cancel, null)
        .show();
  }

  private void edit(String oldName) {
    LinearLayout fields = new LinearLayout(requireContext());
    fields.setOrientation(LinearLayout.VERTICAL);
    int pad = Math.round(20 * getResources().getDisplayMetrics().density);
    fields.setPadding(pad, pad / 2, pad, 0);
    EditText name = new EditText(requireContext());
    name.setHint(R.string.kiwi_action_name);
    name.setSingleLine(true);
    name.setFilters(new InputFilter[] {new InputFilter.LengthFilter(80)});
    fields.addView(name);
    EditText code = new EditText(requireContext());
    code.setHint(R.string.kiwi_action_script);
    code.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE
        | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    code.setMinLines(2);
    code.setMaxLines(6);
    code.setFilters(new InputFilter[] {new InputFilter.LengthFilter(65536)});
    fields.addView(code);
    TextView hint = new TextView(requireContext());
    hint.setText(R.string.kiwi_action_hint);
    fields.addView(hint);
    AlertDialog.Builder b = new AlertDialog.Builder(requireContext())
        .setTitle(R.string.kiwi_action_custom)
        .setView(fields)
        .setNegativeButton(android.R.string.cancel, null)
        .setPositiveButton(R.string.save, null);
    if (oldName != null) {
      name.setText(oldName);
      code.setText(prefs.getString(PREFIX + oldName, ""));
      b.setNeutralButton(R.string.delete, (dialog, which) -> confirmDelete(oldName));
    }
    AlertDialog dialog = editor = b.show();
    dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
      String title = name.getText().toString().trim();
      String source = code.getText().toString().trim();
      if (title.isEmpty() || source.isEmpty()
          || (!title.equals(oldName) && prefs.contains(PREFIX + title))) {
        name.setError(getString(R.string.kiwi_action_required));
        return;
      }
      SharedPreferences.Editor change = prefs.edit();
      if (oldName != null) change.remove(PREFIX + oldName);
      change.putString(PREFIX + title, source).apply();
      if (oldName == null || (PREFIX + oldName).equals(prefs.getString(ACTIVE, ""))) {
        select(AdaptiveToolbarButtonVariant.CUSTOM, PREFIX + title);
      }
      dialog.dismiss();
      populate();
    });
  }

  private void confirmDelete(String name) {
    editor = new AlertDialog.Builder(requireContext())
        .setMessage(getString(R.string.kiwi_action_delete, name))
        .setNegativeButton(android.R.string.cancel, null)
        .setPositiveButton(R.string.delete, (dialog, which) -> {
          if ((PREFIX + name).equals(prefs.getString(ACTIVE, ""))) {
            select(AdaptiveToolbarButtonVariant.AUTO, "auto");
          }
          prefs.edit().remove(PREFIX + name).apply();
          populate();
        }).show();
  }

  @Override
  public void onDestroyView() {
    if (editor != null) editor.dismiss();
    editor = null;
    super.onDestroyView();
  }
}
