#!/bin/bash
# Apple's keyboard against Akkhara's on the same English and French typos.
#
#     tools/latin_ngrams/compare_ios.sh <simulator-udid> [en fr]
#
# KEYBOARDS="apple" runs one keyboard only. REAL_WORD_MODEL=ngram tries the n-gram model (default neural, as the app). SKIP_BUILD=1 reuses build/compare/dd, so two simulators can run languages in parallel.
#
# The simulator needs Akkhara enabled; its keyboard list is set here to Apple
# English (QWERTY), Apple French (QWERTY) and Akkhara. Cases come from
# typo_bench.py --export; results go to build/compare/<keyboard>_<lang>.tsv,
# scored by compare_score.py.
set -euo pipefail
cd "$(dirname "$0")/../.."
sim=$1; shift
langs=${*:-en fr}
out=$PWD/build/compare
mkdir -p "$out"
data=~/Library/Developer/CoreSimulator/Devices/$sim/data

for lang in $langs; do
    [ -f "$out/cases_$lang.tsv" ] || python3 tools/latin_ngrams/typo_bench.py AkkharaKeyboardExtension/akkhara.sqlite \
        --lang "$lang" --text "build/corpus/tatoeba_$lang.txt.gz" --cases 150 --export "$out/cases_$lang.tsv"
done

[ -n "${SKIP_BUILD:-}" ] || xcodebuild build-for-testing -project AkkharaKeyboard.xcodeproj -scheme Akkhara \
    -destination "id=$sim" -derivedDataPath "$out/dd" -quiet

for lang in $langs; do
    for keyboard in ${KEYBOARDS:-apple akkhara}; do
        xcrun simctl shutdown "$sim" 2>/dev/null || true
        apple=$([ "$lang" = fr ] && echo "fr_FR@sw=QWERTY;hw=Automatic" || echo "en_US@sw=QWERTY;hw=Automatic")
        plutil -replace AppleKeyboards -json "[\"$apple\",\"com.forcefidele.akkhara-keyboard.extension\"]" \
            "$data/Library/Preferences/.GlobalPreferences.plist"
        # iOS adds a keyboard for the system language at boot; make it this one.
        plutil -replace AppleLanguages -json "[\"$lang\"]" "$data/Library/Preferences/.GlobalPreferences.plist"
        plutil -replace AppleLocale -string "$([ "$lang" = fr ] && echo fr_FR || echo en_US)" "$data/Library/Preferences/.GlobalPreferences.plist"
        # And the keyboard it opens with is the one last used.
        kp="$data/Library/Preferences/com.apple.keyboard.preferences.plist"
        [ -f "$kp" ] && plutil -replace KeyboardLastUsed -string "$apple" "$kp" \
            && plutil -remove KeyboardLastUsedForLanguage "$kp" 2>/dev/null || true
        group=$(ls "$data"/Containers/Shared/AppGroup/*/Library/Preferences/group.com.forcefidele.akkhara-keyboard.plist)
        plutil -replace key_latin_languages -json "[\"$lang\"]" "$group"
        plutil -replace key_rm_correction_mode -bool NO "$group"
        # Everything else that changes corrections, set rather than inherited.
        plutil -replace key_latin_layout -string qwerty "$group"
        plutil -replace key_real_word_model -string "${REAL_WORD_MODEL:-neural}" "$group"
        # Forget what Akkhara learned: each case is typed twice (typo, then
        # right), so a run teaches it the next run's answers.
        find "$data/Containers/Data/PluginKitPlugin" -path '*Application Support/*' \( -name 'learned-*.json' \
            -o -name 'kept-words.json' -o -name 'rejected-corrections.json' \) -delete 2>/dev/null || true
        for prefs in "$data"/Containers/Data/PluginKitPlugin/*/Library/Preferences/com.forcefidele.akkhara-keyboard*.plist; do
            [ -f "$prefs" ] || continue
            plutil -remove touchModel "$prefs" 2>/dev/null || true
            plutil -remove keptOnceWords "$prefs" 2>/dev/null || true
        done
        plutil -replace key_learned_words_reset -integer $(( $(plutil -extract key_learned_words_reset raw "$group" 2>/dev/null || echo 0) + 1 )) "$group"
        xcrun simctl boot "$sim"
        xcrun simctl bootstatus "$sim" >/dev/null
        sleep 15
        # iOS adds the Mac's input source as a keyboard at boot; take it out again.
        xcrun simctl spawn "$sim" defaults write -g AppleKeyboards -array "$apple" com.forcefidele.akkhara-keyboard.extension
        xcrun simctl spawn "$sim" defaults write com.apple.keyboard.preferences KeyboardLastUsed "$apple"
        TEST_RUNNER_COMPARE_CASES="$out/cases_$lang.tsv" TEST_RUNNER_COMPARE_KEYBOARD=$keyboard \
            xcodebuild test-without-building -project AkkharaKeyboard.xcodeproj -scheme Akkhara \
            -destination "id=$sim" -derivedDataPath "$out/dd" \
            -only-testing:AkkharaKeyboardUITests/KeyboardComparisonUITests 2>&1 \
            | tee "$out/${keyboard}_$lang.log" | grep '^COMPARE' | cut -f2- > "$out/${keyboard}_$lang.tsv" || true
        echo "keyboards: $(xcrun simctl spawn "$sim" defaults read -g AppleKeyboards | tr -d ' \n')"
        echo "$keyboard $lang: $(wc -l < "$out/${keyboard}_$lang.tsv") cases"
    done
done
