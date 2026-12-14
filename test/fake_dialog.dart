/// Whether [cmd] is the app's first look at a pane before an answer (answerPrompt): its screen and dialog kind, no keys.
bool isAnswerLook(String cmd) => cmd.contains('POCKETRIG_NO_SCREEN') && !cmd.contains('send-keys');

/// What that look gets back while Claude Code 2.1.346 shows its Bash dialog for [command] (one line; the layout of
/// test/fixtures/panes/live346_bash.txt): the dialog kind, then the screen.
String bashDialogLook(String command) => 'POCKETRIG_LOOK_5f3a\npermission\n'
    '────────────────────────────────────────\n'
    ' Bash command\n'
    ' Run it\n'
    '╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌\n'
    ' $command\n'
    '╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌\n'
    ' Do you want to proceed?\n'
    ' ❯ 1. Yes\n'
    '   2. Yes, and don’t ask again for: npm run *\n'
    '   3. No\n'
    ' esc to cancel\n';
