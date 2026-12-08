class ReleaseNoteSection {
  const ReleaseNoteSection({required this.title, required this.items});

  final String title;
  final List<String> items;
}

class ReleaseNotes {
  const ReleaseNotes({required this.version, required this.sections});

  final String version;
  final List<ReleaseNoteSection> sections;
}

/// Version-specific notes keyed by the Android build number.
///
/// Add a new entry when a build ships. A missing entry still shows a short
/// generic dialog once, so the update is never silent.
const Map<int, ReleaseNotes> releaseNotesByBuild = {
  4: ReleaseNotes(
    version: '0.1.0',
    sections: [
      ReleaseNoteSection(
        title: 'New',
        items: [
          'Whatâ€™s New now appears once after each update.',
          'Cloud transfer rewards use a rewarded interstitial.',
        ],
      ),
      ReleaseNoteSection(
        title: 'Improved',
        items: [
          'The app opens straight to Home without waiting for an update check.',
          'Pairing no longer reports a false error after it succeeds.',
          'Direct transfers resume the failed file instead of starting over.',
        ],
      ),
      ReleaseNoteSection(
        title: 'Fixed',
        items: [
          'Received direct files now end on a clear completion screen.',
          'Multi-file direct transfers clean up resources correctly.',
        ],
      ),
    ],
  ),
  141: ReleaseNotes(
    version: '0.1.0',
    sections: [
      ReleaseNoteSection(
        title: 'New',
        items: [
          'Nearby transfer works without internet between Android phones on the same Wi-Fi or hotspot.',
          'Nearby devices are found automatically. You can still enter an address when a network hides them.',
          'Received files are saved where you can find them: documents in Downloads/LynkShare, photos and videos in your gallery, and audio in your Music folder.',
          'Tap a received file to open it, and save older received files to your phone from Activity.',
          'Your phoneâ€™s name is shown to nearby devices instead of a random LynkShare code.',
        ],
      ),
      ReleaseNoteSection(
        title: 'Improved',
        items: [
          'The receiver can be found while the app is open on any screen. Control it with Visible nearby in Settings.',
          'A matching code confirms the first pairing. Trust a device once to skip it next time.',
          'Files received from nearby, direct, and cloud transfers now stay on your phone and appear in your folders.',
          'Nearby discovery works on phone hotspots and networks that hide local devices.',
        ],
      ),
      ReleaseNoteSection(
        title: 'Fixed',
        items: [
          'PDFs and documents received nearby could not be opened or found in folders.',
          'The nearby request could wait until the Receive screen was opened; it now appears on the screen you are using.',
          'Files from cloud or direct transfers could be saved into a cloud folder instead of your phone.',
          'The Whatâ€™s New window could show older release notes.',
        ],
      ),
    ],
  ),
};

ReleaseNotes? releaseNotesForBuild(int buildNumber) {
  final exact = releaseNotesByBuild[buildNumber];
  if (exact != null) return exact;
  if (releaseNotesByBuild.isEmpty) return null;
  // A later build without its own entry shows the latest notes, not build 4.
  final latest = releaseNotesByBuild.keys.reduce((a, b) => a > b ? a : b);
  return releaseNotesByBuild[latest];
}
