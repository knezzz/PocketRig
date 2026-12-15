import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/media_index.dart' show artifactUrl;
import '../data/host_store.dart' show isDesktop;
import 'agent_panels.dart' show PanelPreviewHost;
import 'kit.dart';
import 'plugin_tab.dart' show PluginWeb, pluginWebBuilder;
import 'theme.dart';

/// A page Claude published on claude.ai.
bool isArtifactLink(Uri url) => artifactUrl.matchAsPrefix('$url') != null;

void _launch(Uri url, LaunchMode mode) => launchUrl(url, mode: mode).catchError((Object _) => false);

/// Opens a link from a chat or a plugin's card: an artifact in the app, anything else in the browser. On a phone the app's
/// part is the system's in-app browser, where every way to sign in works and is remembered. macOS has none: a page there.
void openLink(BuildContext context, Uri url, {String? title}) {
  if (!isArtifactLink(url)) return _launch(url, LaunchMode.externalApplication);
  if (!isDesktop) return _launch(url, LaunchMode.inAppBrowserView);
  PanelPreviewHost.open(context, (_) => ArtifactPage(url: url, title: title));
}

/// A published artifact on macOS. Artifacts are private, so the first one asks for a claude.ai sign-in, which the web view keeps.
/// shortcut: only the email sign-in works here, Google and Apple leave for the browser; Open in browser is the way round.
class ArtifactPage extends StatelessWidget {
  const ArtifactPage({super.key, required this.url, this.title});
  final Uri url;
  final String? title;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          PageHeader(
            compact: true,
            title: title ?? 'Artifact',
            subtitle: Text('$url', style: mono(context), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                  tooltip: 'Open in browser',
                  onPressed: () => _launch(url, LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new, size: 20)),
            ],
          ),
          Expanded(child: pluginWebBuilder(context, PluginWeb(url: url))),
        ]),
      );
}
