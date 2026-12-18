// Used-colour cases (the app's usedColor and Kotlin's UsedColour agree on these).
//
//   swiftc ios/PocketRigWidget/UsageRings.swift ios/PocketRigWidgetTests/UsedColour/main.swift -o /tmp/used-colour
//   /tmp/used-colour
import Foundation

var failed = 0
for (pct, want) in [(0.0, 0), (59.0, 0), (60.0, 1), (79.0, 1), (80.0, 2), (100.0, 2)] where UsedColour.level(pct) != want {
    failed += 1; print("FAIL \(pct)%: got \(UsedColour.level(pct))")
}
print(failed == 0 ? "used colour: ok" : "used colour: \(failed) failed")
exit(failed == 0 ? 0 : 1)
