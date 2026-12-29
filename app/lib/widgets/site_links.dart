import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'common.dart';

const _site = 'https://weeklygrind.codeneedscoffee.com';

/// Opens a page in the phone's browser, replaceable in tests.
Future<bool> Function(Uri page) openPage = (page) => launchUrl(page, mode: LaunchMode.externalApplication);

/// The privacy policy and the help page. Both stores want the policy within reach, also before signing in.
class SiteLinks extends StatelessWidget {
  const SiteLinks({super.key});

  Future<void> _open(BuildContext context, String page) async {
    var ok = false;
    try {
      ok = await openPage(Uri.parse('$_site/$page'));
    } catch (_) {}
    if (!ok && context.mounted) say(context, 'Your browser didn’t open. The page is at ${_site.substring(8)}/$page');
  }

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, children: [
        for (final (page, name) in const [('privacy', 'Privacy policy'), ('support', 'Help and support')])
          Semantics(
            link: true,
            child: TextButton.icon(
              onPressed: () => _open(context, page),
              icon: const Icon(Icons.open_in_new, size: 20),
              label: Text(name),
            ),
          ),
      ]);
}
