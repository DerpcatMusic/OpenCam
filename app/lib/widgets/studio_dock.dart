import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../controller.dart';
import '../models.dart';
import '../theme.dart';

/// Floating glass top status pill + bottom 4-tab studio dock with progressive disclosure.
class StudioHud extends StatelessWidget {
  const StudioHud({super.key, required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            // Top bar: live telemetry pill (left) + virtual cam & role controls (right).
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: c.hudVisible ? 1.0 : 0.0,
              child: IgnorePointer(
                ignoring: !c.hudVisible,
                child: Row(
                  children: [
                    _StatusPill(controller: c),
                    const Spacer(),
                    if (c.role == AppRole.desktop) ...[
                      _PillButton(
                        icon: Icons.sensors_rounded,
                        label: c.telemetry.vcamActive ? 'Virtual Cam On' : 'Virtual Cam',
                        active: c.telemetry.vcamActive,
                        onTap: c.toggleVcam,
                      ),
                      const SizedBox(width: 8),
                    ],
                    _PillButton(
                      icon: c.role == AppRole.desktop
                          ? Icons.laptop_rounded
                          : Icons.smartphone_rounded,
                      label: c.role == AppRole.desktop ? 'Desktop' : 'Phone',
                      onTap: () => c.switchRole(
                        c.role == AppRole.desktop ? AppRole.phone : AppRole.desktop,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _IconPill(
                      icon: Icons.visibility_off_outlined,
                      tooltip: 'Hide HUD (double-tap canvas to restore)',
                      onTap: c.toggleHud,
                    ),
                  ],
                ),
              ),
            ),

            // Bottom floating panel + 4-button dock.
            Align(
              alignment: Alignment.bottomCenter,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: c.hudVisible ? 1.0 : 0.0,
                child: IgnorePointer(
                  ignoring: !c.hudVisible,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (c.activeTab != null) ...[
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 340),
                          child: _GlassCard(
                            padding: const EdgeInsets.all(16),
                            child: SingleChildScrollView(
                              child: _PanelContent(controller: c),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      _BottomDock(controller: c),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final t = controller.telemetry;
    final live = t.connected;
    final res = t.width > 0 ? '${t.height}p' : 'Standby';
    final fps = t.fps > 0.5 ? ' · ${t.fps.round()} fps' : '';
    final rtt = t.rttMs > 0.1 ? ' · ${t.rttMs.toStringAsFixed(1)} ms' : '';

    return GestureDetector(
      onTap: () => controller.toggleTab(StudioTab.connect),
      child: _GlassCard(
        radius: 999,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: live ? StudioTheme.accent : StudioTheme.textMuted,
              ),
            ),
            const SizedBox(width: 9),
            Text(
              t.peerName.isNotEmpty ? t.peerName : 'OpenCam',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            Text(
              '$res$fps$rtt',
              style: const TextStyle(fontSize: 12, color: StudioTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomDock extends StatelessWidget {
  const _BottomDock({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return _GlassCard(
      radius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DockTab(
            icon: Icons.auto_awesome_outlined,
            label: 'Looks',
            active: controller.activeTab == StudioTab.looks,
            onTap: () => controller.toggleTab(StudioTab.looks),
          ),
          _DockTab(
            icon: Icons.camera_outlined,
            label: 'Camera',
            active: controller.activeTab == StudioTab.camera,
            onTap: () => controller.toggleTab(StudioTab.camera),
          ),
          _DockTab(
            icon: Icons.grid_on_rounded,
            label: 'Scopes',
            active: controller.activeTab == StudioTab.scopes,
            onTap: () => controller.toggleTab(StudioTab.scopes),
          ),
          _DockTab(
            icon: Icons.wifi_tethering_rounded,
            label: 'Connect',
            active: controller.activeTab == StudioTab.connect,
            onTap: () => controller.toggleTab(StudioTab.connect),
          ),
        ],
      ),
    );
  }
}

class _DockTab extends StatelessWidget {
  const _DockTab({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? StudioTheme.accent : StudioTheme.textMuted,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? StudioTheme.textPrimary : StudioTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PanelContent extends StatelessWidget {
  const _PanelContent({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return switch (controller.activeTab!) {
      StudioTab.looks => _LooksPanel(controller: controller),
      StudioTab.camera => _CameraPanel(controller: controller),
      StudioTab.scopes => _ScopesPanel(controller: controller),
      StudioTab.connect => _ConnectPanel(controller: controller),
    };
  }
}

class _LooksPanel extends StatelessWidget {
  const _LooksPanel({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l = c.look;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('Looks & WGSL Shaders',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Spacer(),
            TextButton(
              onPressed: c.resetLook,
              style: TextButton.styleFrom(
                foregroundColor: StudioTheme.textMuted,
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Reset'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: kLookPresets.map((p) {
            final selected = c.activePreset == p.name;
            return GestureDetector(
              onTap: () => c.applyPreset(p),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: selected
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.white.withValues(alpha: 0.04),
                  border: Border.all(
                    color: selected ? StudioTheme.accent : StudioTheme.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(p.swatch),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(p.name, style: const TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        _StudioSlider(
          label: 'Exposure',
          value: l.exposure,
          min: -2.0,
          max: 2.0,
          display: '${l.exposure >= 0 ? '+' : ''}${l.exposure.toStringAsFixed(2)} EV',
          onChanged: (v) => c.updateLook(l.copyWith(exposure: v)),
        ),
        _StudioSlider(
          label: 'Contrast',
          value: l.contrast,
          min: 0.5,
          max: 1.8,
          display: '${(l.contrast * 100).round()}%',
          onChanged: (v) => c.updateLook(l.copyWith(contrast: v)),
        ),
        _StudioSlider(
          label: 'Saturation',
          value: l.saturation,
          min: 0.0,
          max: 2.0,
          display: '${(l.saturation * 100).round()}%',
          onChanged: (v) => c.updateLook(l.copyWith(saturation: v)),
        ),
        _StudioSlider(
          label: 'Warmth',
          value: l.warmth,
          min: -1.0,
          max: 1.0,
          display: '${(l.warmth * 100).round()}',
          onChanged: (v) => c.updateLook(l.copyWith(warmth: v)),
        ),
        _StudioSlider(
          label: 'Tint',
          value: l.tint,
          min: -1.0,
          max: 1.0,
          display: '${(l.tint * 100).round()}',
          onChanged: (v) => c.updateLook(l.copyWith(tint: v)),
        ),
        _StudioSlider(
          label: 'Sharpen',
          value: l.sharpen,
          min: 0.0,
          max: 1.5,
          display: '${(l.sharpen * 100).round()}%',
          onChanged: (v) => c.updateLook(l.copyWith(sharpen: v)),
        ),
        _StudioSlider(
          label: 'Vignette',
          value: l.vignette,
          min: 0.0,
          max: 1.0,
          display: '${(l.vignette * 100).round()}%',
          onChanged: (v) => c.updateLook(l.copyWith(vignette: v)),
        ),
        _StudioSlider(
          label: 'Lens Curve',
          value: l.distortion,
          min: -0.45,
          max: 0.45,
          display: '${(l.distortion * 100).round()}',
          onChanged: (v) => c.updateLook(l.copyWith(distortion: v)),
        ),
      ],
    );
  }
}

class _CameraPanel extends StatelessWidget {
  const _CameraPanel({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final cam = c.camera;
    final l = c.look;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Camera & Optics',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _ChipToggle(
              label: '720p',
              active: cam.height == 720,
              onTap: () => c.updateCamera(cam.copyWith(width: 1280, height: 720)),
            ),
            _ChipToggle(
              label: '1080p',
              active: cam.height == 1080,
              onTap: () => c.updateCamera(cam.copyWith(width: 1920, height: 1080)),
            ),
            _ChipToggle(
              label: '4K',
              active: cam.height == 2160,
              onTap: () => c.updateCamera(cam.copyWith(width: 3840, height: 2160)),
            ),
            _ChipToggle(
              label: '${cam.fps} fps',
              active: cam.fps == 60,
              onTap: () => c.updateCamera(cam.copyWith(fps: cam.fps == 60 ? 30 : 60)),
            ),
            _ChipToggle(
              label: 'H.264',
              active: cam.codec == 'h264',
              onTap: () => c.updateCamera(cam.copyWith(codec: 'h264')),
            ),
            _ChipToggle(
              label: 'HEVC',
              active: cam.codec == 'hevc',
              onTap: () => c.updateCamera(cam.copyWith(codec: 'hevc')),
            ),
            _ChipToggle(
              label: 'AV1',
              active: cam.codec == 'av1',
              onTap: () => c.updateCamera(cam.copyWith(codec: 'av1')),
            ),
            _ChipToggle(
              label: 'Mirror',
              active: l.mirror,
              onTap: () =>
                  c.updateLook(l.copyWith(mirror: !l.mirror), clearPreset: false),
            ),
            _ChipToggle(
              label: 'Rotate ${l.rotationTurns * 90}°',
              active: l.rotationTurns != 0,
              onTap: () => c.updateLook(
                l.copyWith(rotationTurns: (l.rotationTurns + 1) % 4),
                clearPreset: false,
              ),
            ),
            _ChipToggle(
              label: 'Torch',
              active: cam.torch,
              onTap: () => c.updateCamera(cam.copyWith(torch: !cam.torch)),
            ),
            _ChipToggle(
              label: 'Auto AE',
              active: cam.autoExposure,
              onTap: () =>
                  c.updateCamera(cam.copyWith(autoExposure: !cam.autoExposure)),
            ),
            _ChipToggle(
              label: 'Auto AF',
              active: cam.autoFocus,
              onTap: () =>
                  c.updateCamera(cam.copyWith(autoFocus: !cam.autoFocus)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _StudioSlider(
          label: 'Zoom',
          value: cam.zoom,
          min: 1.0,
          max: 8.0,
          display: '${cam.zoom.toStringAsFixed(1)}×',
          onChanged: (v) => c.updateCamera(cam.copyWith(zoom: v)),
        ),
        _StudioSlider(
          label: 'ISO',
          value: cam.iso.toDouble(),
          min: 50,
          max: 3200,
          display: cam.autoExposure ? 'Auto' : '${cam.iso}',
          onChanged: (v) => c.updateCamera(
              cam.copyWith(autoExposure: false, iso: v.round())),
        ),
        _StudioSlider(
          label: 'Shutter',
          value: cam.shutterUs.toDouble(),
          min: 500,
          max: 33333,
          display: cam.autoExposure
              ? 'Auto'
              : '1/${(1000000 / cam.shutterUs).round()}s',
          onChanged: (v) => c.updateCamera(
              cam.copyWith(autoExposure: false, shutterUs: v.round())),
        ),
        _StudioSlider(
          label: 'Focus',
          value: cam.focusDistance,
          min: 0.0,
          max: 10.0,
          display: cam.autoFocus ? 'AF' : '${cam.focusDistance.toStringAsFixed(1)} D',
          onChanged: (v) => c.updateCamera(
              cam.copyWith(autoFocus: false, focusDistance: v)),
        ),
      ],
    );
  }
}

class _ScopesPanel extends StatelessWidget {
  const _ScopesPanel({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l = c.look;
    final t = c.telemetry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Scopes & Pipeline Telemetry',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _ChipToggle(
              label: 'Rule of Thirds Grid',
              active: c.showGrid,
              onTap: c.toggleGrid,
            ),
            _ChipToggle(
              label: 'Focus Peaking',
              active: l.peaking > 0.01,
              onTap: () => c.updateLook(
                l.copyWith(peaking: l.peaking > 0.01 ? 0.0 : 0.75),
                clearPreset: false,
              ),
            ),
            _ChipToggle(
              label: 'Zebra 92%',
              active: l.zebra > 0.01,
              onTap: () => c.updateLook(
                l.copyWith(zebra: l.zebra > 0.01 ? 0.0 : 0.92),
                clearPreset: false,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: StudioTheme.border),
          ),
          child: Wrap(
            spacing: 20,
            runSpacing: 8,
            children: [
              _Metric('GPU Shader', t.gpuBackend.isEmpty ? 'cpu' : t.gpuBackend),
              _Metric('Transport', t.mode),
              _Metric('Resolution', '${t.width}×${t.height}'),
              _Metric('Rate', '${t.fps.toStringAsFixed(1)} fps'),
              _Metric('RTT', '${t.rttMs.toStringAsFixed(1)} ms'),
              _Metric('Bitrate', '${t.bitrateMbps.toStringAsFixed(1)} Mbps'),
              _Metric('Dropped', '${t.framesDropped}'),
              _Metric('Virtual Cam', t.vcamActive ? t.vcamDevice : 'Off'),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConnectPanel extends StatefulWidget {
  const _ConnectPanel({required this.controller});
  final StudioController controller;

  @override
  State<_ConnectPanel> createState() => _ConnectPanelState();
}

class _ConnectPanelState extends State<_ConnectPanel> {
  final _uriCtrl = TextEditingController();

  @override
  void dispose() {
    _uriCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (c.role == AppRole.phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Pair with Desktop (QUIC TLS 1.3)',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          if (c.pairingUri.isNotEmpty)
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: QrImageView(data: c.pairingUri, size: 112),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Scan or paste this link on your PC over Wi-Fi, USB, or Tailscale:',
                        style: TextStyle(
                            fontSize: 12, color: StudioTheme.textMuted),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        c.pairingUri,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'monospace'),
                      ),
                      const SizedBox(height: 8),
                      _ChipToggle(
                        label: 'Copy Link',
                        active: false,
                        onTap: () =>
                            Clipboard.setData(ClipboardData(text: c.pairingUri)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('Connect Phone (QUIC · USB · Tailscale)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Spacer(),
            _ChipToggle(
              label: 'USB (ADB)',
              active: false,
              onTap: c.connectUsb,
            ),
            const SizedBox(width: 8),
            _ChipToggle(
              label: 'Test Sensor',
              active: c.telemetry.mode == 'studio-demo',
              onTap: c.startStudioDemo,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (c.peers.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: c.peers
                .map(
                  (p) => _ChipToggle(
                    label: '${p.name} (${p.host})',
                    active: c.telemetry.peerAddr.startsWith(p.host),
                    onTap: () => c.connectPeer(p),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _uriCtrl,
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: 'opencam2://host:4938?fp=...',
                  hintStyle: const TextStyle(color: StudioTheme.textMuted),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.05),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: StudioTheme.border),
                  ),
                ),
                onSubmitted: c.connectUri,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => c.connectUri(_uriCtrl.text),
              child: const Text('Connect'),
            ),
          ],
        ),
        if (c.telemetry.lastError.isNotEmpty || c.statusMessage.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            c.telemetry.lastError.isNotEmpty
                ? c.telemetry.lastError
                : c.statusMessage,
            style: TextStyle(
              fontSize: 12,
              color: c.telemetry.lastError.isNotEmpty
                  ? StudioTheme.danger
                  : StudioTheme.textMuted,
            ),
          ),
        ],
      ],
    );
  }
}

class _StudioSlider extends StatelessWidget {
  const _StudioSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, color: StudioTheme.textMuted)),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 64,
            child: Text(
              display,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 11.5,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChipToggle extends StatelessWidget {
  const _ChipToggle({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: active
              ? StudioTheme.accent.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.05),
          border: Border.all(
            color: active ? StudioTheme.accent : StudioTheme.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: active ? StudioTheme.accent : StudioTheme.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.icon,
    required this.label,
    this.active = false,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: _GlassCard(
        radius: 999,
        borderColor: active ? StudioTheme.accent : StudioTheme.border,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 15,
                color: active ? StudioTheme.accent : StudioTheme.textMuted),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: active ? StudioTheme.accent : StudioTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconPill extends StatelessWidget {
  const _IconPill({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: _GlassCard(
          radius: 999,
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 16, color: StudioTheme.textMuted),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 11, color: StudioTheme.textMuted)),
        const SizedBox(height: 2),
        Text(value,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

class _GlassCard extends StatelessWidget {
  const _GlassCard({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 18,
    this.borderColor = StudioTheme.border,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: StudioTheme.glass,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: borderColor),
          ),
          child: child,
        ),
      ),
    );
  }
}
