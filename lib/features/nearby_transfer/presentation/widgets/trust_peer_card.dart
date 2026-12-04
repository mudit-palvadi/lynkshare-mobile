import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';

/// Lets the user pin a peer's identity after a verified transfer.
class TrustPeerCard extends StatelessWidget {
  const TrustPeerCard({
    super.key,
    required this.name,
    required this.trusted,
    required this.onTrust,
    this.autoAccept = false,
    this.onAlwaysTrust,
  });

  final String name;
  final bool trusted;
  final VoidCallback onTrust;
  final bool autoAccept;
  final VoidCallback? onAlwaysTrust;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.border),
      ),
      child: trusted
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.verified_user_rounded,
                      color: theme.secondary,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$name is a trusted device.',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                if (autoAccept)
                  const Padding(
                    padding: EdgeInsets.only(top: 6, left: 32),
                    child: Text(
                      'Files from this device are accepted automatically.',
                    ),
                  )
                else if (onAlwaysTrust != null) ...[
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: onAlwaysTrust,
                    child: const Text('Always accept files from this device'),
                  ),
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      color: theme.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Trust $name?',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  "Save this device's identity so it can skip the matching "
                  'code next time.',
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: onTrust,
                  child: const Text('Trust this device'),
                ),
                if (onAlwaysTrust != null) ...[
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: onAlwaysTrust,
                    child: const Text('Always accept files from this device'),
                  ),
                  const Text(
                    'Always accept also starts future transfers without the '
                    'file review.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
    );
  }
}
