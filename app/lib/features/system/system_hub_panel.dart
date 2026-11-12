import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../audio/audio_panel.dart';
import '../display/display_panel.dart';
import '../power/power_panel.dart';

enum _SystemSubTab { displays, audio, power }

/// Unified System workspace combining Displays (+ Default screen picker), Audio, and Power.
class SystemHubPanel extends ConsumerStatefulWidget {
  const SystemHubPanel({super.key});

  @override
  ConsumerState<SystemHubPanel> createState() => _SystemHubPanelState();
}

class _SystemHubPanelState extends ConsumerState<SystemHubPanel> {
  _SystemSubTab _subTab = _SystemSubTab.displays;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text(
              'System',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
              ),
            ),
            const Spacer(),
            SizedBox(
              width: 300,
              child: CupertinoSlidingSegmentedControl<_SystemSubTab>(
                groupValue: _subTab,
                thumbColor: DockTheme.surfaceElevated,
                backgroundColor: Colors.black.withValues(alpha: 0.45),
                children: const {
                  _SystemSubTab.displays: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('Displays', style: TextStyle(fontSize: 13)),
                  ),
                  _SystemSubTab.audio: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('Audio', style: TextStyle(fontSize: 13)),
                  ),
                  _SystemSubTab.power: Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('Power', style: TextStyle(fontSize: 13)),
                  ),
                },
                onValueChanged: (value) {
                  if (value != null) {
                    setState(() => _subTab = value);
                  }
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: switch (_subTab) {
            _SystemSubTab.displays => const DisplayPanel(embedded: true),
            _SystemSubTab.audio => const AudioPanel(embedded: true),
            _SystemSubTab.power => const PowerPanel(embedded: true),
          },
        ),
      ],
    );
  }
}
