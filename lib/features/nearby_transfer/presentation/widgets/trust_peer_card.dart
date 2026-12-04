import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';

/// Lets the user pin a peer's identity after a verified transfer.
class TrustPeerCard extends StatelessWidget {
  const TrustPeerCard({
    super.key,
    required this.name,
    required this.trusted,
    required this.onTrust,
  });

  final String name;
  final bool trusted;
  final VoidCallback onTrust;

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
          ? Row(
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
                  "Save this device's identity so it is recognized on this "
                  'network next time.',
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: onTrust,
                  child: const Text('Trust this device'),
                ),
              ],
            ),
    );
  }
}
