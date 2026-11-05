# iOS Akkhara clipboard badges

The iOS extension now uses the same watercolor-inspired keycap artwork as Android. Android VectorDrawable paths were converted to SVG, preserving path geometry, rotation, colours and opacity. The images are stored in a vector-preserving asset catalog at 28 points. The existing Text and Link chips retain their layout, subtitle, animation, accessible Paste action, and generic labels; clipboard values are not read to render the badges. The Image badge is bundled for consistency but does not add image pasting to iOS.

Verification: the iOS app and extension build passed. The opt-in real keyboard UI test passed for Text and Link in light and dark modes on iPhone 17 / iOS 26.5. Screenshots are exported from the successful xcresult attachments. Simulator appearance was restored to light. Full Access was initially off and enabled in the simulator to exercise real clipboard offers. Earlier failed fixture setup runs remain in the diagnostic light/ folder; successful captures are the named PNGs in this folder and the light-success/dark-success folders.

Reproduce with TEST_RUNNER_CLIPBOARD_BADGE_VISUAL=1 xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:AkkharaKeyboardUITests/ClipboardBadgeUITests test. The test enables Full Access for the simulator keyboard through Settings if necessary.
