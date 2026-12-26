/// What the app means by now for anything shown against a time it was told (ages, resets, working or idle). Read the time only
/// through [appNow]: tests pin it with [debugClock], so a board reads the same all run, on any day and at any hour.
DateTime appNow() => debugClock ?? DateTime.now();

/// Set by tests (and the demo) to pin [appNow].
DateTime? debugClock;
