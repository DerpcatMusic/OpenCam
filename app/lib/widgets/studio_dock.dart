import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../controller.dart';
import '../models.dart';
import '../theme.dart';
import 'spectrum_icons.dart';

/// 1:1 Adobe Spectrum 2 vertical left tool rail (64px).
class StudioVerticalRail extends StatelessWidget {
  const StudioVerticalRail({super.key, required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Container(
      width: 64,
      decoration: const BoxDecoration(
        color: StudioTheme.gray75,
        border: Border(right: BorderSide(color: StudioTheme.borderSubtle)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          _SpectrumRailTool(
            glyph: SpectrumGlyph.qrCode,
            label: 'Connect',
            active: c.activeTab == StudioTab.connect,
            statusColor:
                c.telemetry.connected ? StudioTheme.positiveBright : null,
            onTap: () => c.selectTab(StudioTab.connect),
          ),
          _SpectrumRailTool(
            glyph: SpectrumGlyph.looks,
            label: 'Looks',
            active: c.activeTab == StudioTab.looks,
            onTap: () => c.selectTab(StudioTab.looks),
          ),
          _SpectrumRailTool(
            glyph: SpectrumGlyph.camera,
            label: 'Camera',
            active: c.activeTab == StudioTab.camera,
            onTap: () => c.selectTab(StudioTab.camera),
          ),
          if (c.proMode)
            _SpectrumRailTool(
              glyph: SpectrumGlyph.scopes,
              label: 'Scopes',
              active: c.activeTab == StudioTab.scopes,
              onTap: () => c.selectTab(StudioTab.scopes),
            ),
          if (c.role == AppRole.desktop)
            _SpectrumRailTool(
              glyph: SpectrumGlyph.broadcast,
              label: 'Output',
              active: c.activeTab == StudioTab.output,
              statusColor:
                  c.telemetry.vcamActive ? StudioTheme.positiveBright : null,
              onTap: () => c.selectTab(StudioTab.output),
            ),
          const Spacer(),
          const Divider(height: 1, color: StudioTheme.borderSubtle),
          const SizedBox(height: 6),
          _SpectrumRailTool(
            glyph: SpectrumGlyph.grid,
            label: 'Grid',
            active: c.showGrid,
            onTap: c.toggleGrid,
          ),
          _SpectrumRailTool(
            glyph: c.role == AppRole.desktop
                ? SpectrumGlyph.laptop
                : SpectrumGlyph.phone,
            label: c.role == AppRole.desktop ? 'PC' : 'Phone',
            active: false,
            onTap: () => c.switchRole(
              c.role == AppRole.desktop ? AppRole.phone : AppRole.desktop,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _SpectrumRailTool extends StatelessWidget {
  const _SpectrumRailTool({
    required this.glyph,
    required this.label,
    required this.active,
    this.statusColor,
    required this.onTap,
  });

  final SpectrumGlyph glyph;
  final String label;
  final bool active;
  final Color? statusColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: active ? StudioTheme.gray200 : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            hoverColor: StudioTheme.gray200,
            onTap: onTap,
            child: SizedBox(
              width: 52,
              height: 48,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (active)
                    Positioned(
                      left: 0,
                      top: 10,
                      bottom: 10,
                      child: Container(
                        width: 2.5,
                        decoration: BoxDecoration(
                          color: StudioTheme.blueAccentHover,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SpectrumIcon(
                        glyph,
                        size: 18,
                        color: active
                            ? StudioTheme.gray900
                            : StudioTheme.gray700,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w500,
                          color: active
                              ? StudioTheme.gray900
                              : StudioTheme.gray700,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ],
                  ),
                  if (statusColor != null)
                    Positioned(
                      top: 6,
                      right: 8,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: statusColor,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 1:1 Adobe Spectrum 2 application header bar (44px) with Simple | Pro toggle.
class StudioTopBar extends StatelessWidget {
  const StudioTopBar({super.key, required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = c.telemetry;
    final live = t.connected;
    final res = t.width > 0 ? '${t.width}×${t.height}' : 'Waiting for phone';
    final fps = t.fps > 0.5 ? ' · ${t.fps.round()} fps' : '';
    final rtt = t.rttMs > 0.1 ? ' · ${t.rttMs.toStringAsFixed(1)} ms' : '';

    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: StudioTheme.gray75,
        border: Border(bottom: BorderSide(color: StudioTheme.borderSubtle)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 600;
          final ultraCompact = constraints.maxWidth < 430;
          return Row(
            children: [
              const SpectrumIcon(
                SpectrumGlyph.aperture,
                size: 18,
                color: StudioTheme.gray900,
              ),
              if (!ultraCompact) ...[
                const SizedBox(width: 8),
                const Text(
                  'OpenCam',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: StudioTheme.gray900,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
              if (!compact) ...[
                const SizedBox(width: 12),
                Container(width: 1, height: 16, color: StudioTheme.borderSubtle),
                const SizedBox(width: 12),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: live ? StudioTheme.positiveBright : StudioTheme.notice,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t.peerName.isNotEmpty
                        ? '${t.peerName}  ·  $res$fps$rtt'
                        : '$res$fps$rtt',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: StudioTheme.gray700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              const SizedBox(width: 8),
              // Simple | Pro mode switch (Noob-friendly default + Camo-level Pro)
              _ModeTogglePill(
                proMode: c.proMode,
                onChanged: c.setProMode,
              ),
              const SizedBox(width: 8),
              if (c.role == AppRole.desktop)
                _SpectrumHeaderPill(
                  glyph: SpectrumGlyph.broadcast,
                  label: compact
                      ? 'VCam'
                      : (t.vcamActive ? 'Virtual Cam Live' : 'Virtual Cam'),
                  active: t.vcamActive,
                  activeColor: StudioTheme.positive,
                  onTap: c.toggleVcam,
                ),
              if (c.role == AppRole.phone)
                _SpectrumHeaderPill(
                  glyph: SpectrumGlyph.qrScan,
                  label: c.scanningQr
                      ? 'Scanning…'
                      : (compact ? 'Scan' : 'Scan PC Code'),
                  active: c.scanningQr,
                  activeColor: StudioTheme.blueAccent,
                  onTap: c.toggleQrScan,
                ),
              if (c.activeTab != null && !compact) ...[
                const SizedBox(width: 6),
                _SpectrumQuietIconBtn(
                  glyph: SpectrumGlyph.chevronLeft,
                  tooltip: 'Collapse panel',
                  onTap: c.closePanel,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ModeTogglePill extends StatelessWidget {
  const _ModeTogglePill({required this.proMode, required this.onChanged});
  final bool proMode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      decoration: BoxDecoration(
        color: StudioTheme.gray200,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: StudioTheme.borderControl),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ModeSeg(
            label: 'Simple',
            active: !proMode,
            onTap: () => onChanged(false),
          ),
          _ModeSeg(
            label: 'Pro',
            active: proMode,
            onTap: () => onChanged(true),
          ),
        ],
      ),
    );
  }
}

class _ModeSeg extends StatelessWidget {
  const _ModeSeg({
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
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: active ? StudioTheme.blueAccent : Colors.transparent,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? StudioTheme.gray900 : StudioTheme.gray700,
          ),
        ),
      ),
    );
  }
}

/// 1:1 Adobe Spectrum 2 docked side inspector panel (304px).
class StudioInspectorPanel extends StatelessWidget {
  const StudioInspectorPanel({
    super.key,
    required this.controller,
    this.compact = false,
  });
  final StudioController controller;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tab = controller.activeTab;
    if (tab == null) return const SizedBox.shrink();

    return Container(
      width: compact ? double.infinity : 304,
      decoration: BoxDecoration(
        color: StudioTheme.gray100,
        border: Border(
          right: compact
              ? BorderSide.none
              : const BorderSide(color: StudioTheme.borderSubtle),
          top: compact
              ? const BorderSide(color: StudioTheme.borderSubtle)
              : BorderSide.none,
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        children: [
          switch (tab) {
            StudioTab.connect => _ConnectSection(controller: controller),
            StudioTab.looks => _LooksSection(controller: controller),
            StudioTab.camera => _CameraSection(controller: controller),
            StudioTab.scopes => _ScopesSection(controller: controller),
            StudioTab.output => _OutputSection(controller: controller),
          },
        ],
      ),
    );
  }
}

/// Compact Spectrum bottom bar for narrow phone screens.
class StudioMobileNav extends StatelessWidget {
  const StudioMobileNav({super.key, required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Container(
      height: 56,
      decoration: const BoxDecoration(
        color: StudioTheme.gray75,
        border: Border(top: BorderSide(color: StudioTheme.borderSubtle)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _MobileNavBtn(
            glyph: SpectrumGlyph.qrScan,
            label: 'Connect',
            active: c.activeTab == StudioTab.connect,
            onTap: () => c.selectTab(StudioTab.connect),
          ),
          _MobileNavBtn(
            glyph: SpectrumGlyph.looks,
            label: 'Looks',
            active: c.activeTab == StudioTab.looks,
            onTap: () => c.selectTab(StudioTab.looks),
          ),
          _MobileNavBtn(
            glyph: SpectrumGlyph.camera,
            label: 'Camera',
            active: c.activeTab == StudioTab.camera,
            onTap: () => c.selectTab(StudioTab.camera),
          ),
          if (c.proMode)
            _MobileNavBtn(
              glyph: SpectrumGlyph.scopes,
              label: 'Scopes',
              active: c.activeTab == StudioTab.scopes,
              onTap: () => c.selectTab(StudioTab.scopes),
            ),
        ],
      ),
    );
  }
}

class _MobileNavBtn extends StatelessWidget {
  const _MobileNavBtn({
    required this.glyph,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final SpectrumGlyph glyph;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpectrumIcon(
              glyph,
              size: 18,
              color: active ? StudioTheme.blueAccentHover : StudioTheme.gray700,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? StudioTheme.gray900 : StudioTheme.gray700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectSection extends StatefulWidget {
  const _ConnectSection({required this.controller});
  final StudioController controller;

  @override
  State<_ConnectSection> createState() => _ConnectSectionState();
}

class _ConnectSectionState extends State<_ConnectSection> {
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
          const _SpectrumHeader('Connect to PC'),
          const SizedBox(height: 12),
          SpectrumPillButton(
            label: c.scanningQr ? 'Stop Scanning' : 'Scan PC QR Code',
            glyph: SpectrumGlyph.qrScan,
            primary: true,
            expanded: true,
            onTap: c.toggleQrScan,
          ),
          if (c.proMode) ...[
            const SizedBox(height: 16),
            const _FieldLabel('PC Pairing Link'),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _uriCtrl,
                    style: const TextStyle(fontSize: 12),
                    decoration: _spectrumInput('opencam2://...'),
                    onSubmitted: c.streamToPcUri,
                  ),
                ),
                const SizedBox(width: 6),
                SpectrumPillButton(
                  label: 'Go',
                  primary: true,
                  onTap: () => c.streamToPcUri(_uriCtrl.text),
                ),
              ],
            ),
          ],
          if (c.pairingUri.isNotEmpty) ...[
            const SizedBox(height: 18),
            const _FieldLabel('This phone\'s QR code'),
            const SizedBox(height: 8),
            Center(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: QrImageView(data: c.pairingUri, size: 144),
              ),
            ),
          ],
        ],
      );
    }

    final isDemo = c.telemetry.mode == 'studio-demo';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SpectrumHeader('Connect Phone'),
        const SizedBox(height: 8),
        const Text(
          'Open OpenCam on your phone and scan this code. Works on Wi-Fi or Tailscale automatically.',
          style: TextStyle(
              fontSize: 12, color: StudioTheme.gray700, height: 1.4),
        ),
        const SizedBox(height: 12),
        Center(
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
            ),
            child: QrImageView(
              data: c.pairingUri.isNotEmpty
                  ? c.pairingUri
                  : 'opencam2://127.0.0.1:4938',
              size: 148,
              backgroundColor: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SpectrumPillButton(
                label: 'Copy Link',
                glyph: SpectrumGlyph.copy,
                expanded: true,
                onTap: () =>
                    Clipboard.setData(ClipboardData(text: c.pairingUri)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SpectrumPillButton(
                label: isDemo ? 'Stop Test' : 'Test Cam',
                glyph: isDemo ? SpectrumGlyph.stop : SpectrumGlyph.play,
                primary: isDemo,
                expanded: true,
                onTap: c.toggleStudioDemo,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Divider(height: 1, color: StudioTheme.borderSubtle),
        const SizedBox(height: 14),
        const _FieldLabel('USB Cable (Zero-Lag)'),
        const SizedBox(height: 6),
        SpectrumPillButton(
          label: c.env.usbPhone.isNotEmpty
              ? 'Connect ${c.env.usbPhone}'
              : 'Connect USB Phone',
          glyph: SpectrumGlyph.usb,
          primary: true,
          expanded: true,
          onTap: c.connectUsb,
        ),
        if (c.peers.isNotEmpty) ...[
          const SizedBox(height: 16),
          const _FieldLabel('Phones on Network'),
          const SizedBox(height: 6),
          ...c.peers.map(
            (p) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _SpectrumListRow(
                title: p.name,
                subtitle: p.host,
                selected: c.telemetry.peerAddr.startsWith(p.host),
                onTap: () => c.connectPeer(p),
              ),
            ),
          ),
        ],
        if (c.proMode) ...[
          const SizedBox(height: 16),
          const _FieldLabel('Manual Pairing Link'),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _uriCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: _spectrumInput('opencam2://host:4938?...'),
                  onSubmitted: c.connectUri,
                ),
              ),
              const SizedBox(width: 6),
              SpectrumPillButton(
                label: 'Join',
                onTap: () => c.connectUri(_uriCtrl.text),
              ),
            ],
          ),
        ],
        if (c.telemetry.lastError.isNotEmpty || c.statusMessage.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            c.telemetry.lastError.isNotEmpty
                ? c.telemetry.lastError
                : c.statusMessage,
            style: TextStyle(
              fontSize: 11.5,
              color: c.telemetry.lastError.isNotEmpty
                  ? StudioTheme.negative
                  : StudioTheme.gray700,
              height: 1.35,
            ),
          ),
        ],
      ],
    );
  }
}

class _LooksSection extends StatelessWidget {
  const _LooksSection({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l = c.look;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SpectrumHeader(
          'Looks & Shaders',
          trailing: _SpectrumQuietIconBtn(
            glyph: SpectrumGlyph.reset,
            tooltip: 'Reset all look parameters',
            onTap: c.resetLook,
          ),
        ),
        const SizedBox(height: 12),
        const _FieldLabel('Presets'),
        const SizedBox(height: 8),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          childAspectRatio: 3.1,
          children: kLookPresets.map((p) {
            final selected = c.activePreset == p.name;
            return _PresetTile(
              name: p.name,
              swatch: Color(p.swatch),
              selected: selected,
              onTap: () => c.applyPreset(p),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        const Divider(height: 1, color: StudioTheme.borderSubtle),
        const SizedBox(height: 14),
        _FieldLabel(c.proMode ? 'Light & Color' : 'Quick Adjustments'),
        const SizedBox(height: 8),
        _SpectrumSlider(
          label: 'Exposure',
          value: l.exposure,
          defaultValue: 0.0,
          min: -2.0,
          max: 2.0,
          display:
              '${l.exposure >= 0 ? '+' : ''}${l.exposure.toStringAsFixed(2)}',
          onChanged: (v) => c.updateLook(l.copyWith(exposure: v)),
          onReset: () => c.updateLook(l.copyWith(exposure: 0.0)),
        ),
        if (c.proMode) ...[
          _SpectrumSlider(
            label: 'Contrast',
            value: l.contrast,
            defaultValue: 1.0,
            min: 0.5,
            max: 1.8,
            display: '${(l.contrast * 100).round()}%',
            onChanged: (v) => c.updateLook(l.copyWith(contrast: v)),
            onReset: () => c.updateLook(l.copyWith(contrast: 1.0)),
          ),
          _SpectrumSlider(
            label: 'Saturation',
            value: l.saturation,
            defaultValue: 1.0,
            min: 0.0,
            max: 2.0,
            display: '${(l.saturation * 100).round()}%',
            onChanged: (v) => c.updateLook(l.copyWith(saturation: v)),
            onReset: () => c.updateLook(l.copyWith(saturation: 1.0)),
          ),
        ],
        _SpectrumSlider(
          label: 'Temperature',
          value: l.warmth,
          defaultValue: 0.0,
          min: -1.0,
          max: 1.0,
          display: '${(l.warmth * 100).round()}',
          onChanged: (v) => c.updateLook(l.copyWith(warmth: v)),
          onReset: () => c.updateLook(l.copyWith(warmth: 0.0)),
        ),
        if (c.proMode)
          _SpectrumSlider(
            label: 'Tint',
            value: l.tint,
            defaultValue: 0.0,
            min: -1.0,
            max: 1.0,
            display: '${(l.tint * 100).round()}',
            onChanged: (v) => c.updateLook(l.copyWith(tint: v)),
            onReset: () => c.updateLook(l.copyWith(tint: 0.0)),
          ),
        _SpectrumSlider(
          label: 'Sharpen',
          value: l.sharpen,
          defaultValue: 0.0,
          min: 0.0,
          max: 1.5,
          display: '${(l.sharpen * 100).round()}%',
          onChanged: (v) => c.updateLook(l.copyWith(sharpen: v)),
          onReset: () => c.updateLook(l.copyWith(sharpen: 0.0)),
        ),
        if (c.proMode) ...[
          const SizedBox(height: 10),
          const Divider(height: 1, color: StudioTheme.borderSubtle),
          const SizedBox(height: 12),
          const _FieldLabel('Optics'),
          const SizedBox(height: 8),
          _SpectrumSlider(
            label: 'Vignette',
            value: l.vignette,
            defaultValue: 0.0,
            min: 0.0,
            max: 1.0,
            display: '${(l.vignette * 100).round()}%',
            onChanged: (v) => c.updateLook(l.copyWith(vignette: v)),
            onReset: () => c.updateLook(l.copyWith(vignette: 0.0)),
          ),
          _SpectrumSlider(
            label: 'Distortion',
            value: l.distortion,
            defaultValue: 0.0,
            min: -0.45,
            max: 0.45,
            display: '${(l.distortion * 100).round()}',
            onChanged: (v) => c.updateLook(l.copyWith(distortion: v)),
            onReset: () => c.updateLook(l.copyWith(distortion: 0.0)),
          ),
        ] else ...[
          const SizedBox(height: 10),
          _ProHintCard(
            text: 'Need Contrast, Saturation, Tint, Vignette & Lens Curve?',
            onSwitchPro: () => c.setProMode(true),
          ),
        ],
      ],
    );
  }
}

class _CameraSection extends StatefulWidget {
  const _CameraSection({required this.controller});
  final StudioController controller;

  @override
  State<_CameraSection> createState() => _CameraSectionState();
}

class _CameraSectionState extends State<_CameraSection> {
  final _wCtrl = TextEditingController();
  final _hCtrl = TextEditingController();
  int _lastW = 0;
  int _lastH = 0;

  @override
  void dispose() {
    _wCtrl.dispose();
    _hCtrl.dispose();
    super.dispose();
  }

  void _syncResControllers(CameraState cam) {
    if (_lastW != cam.width || _lastH != cam.height) {
      _lastW = cam.width;
      _lastH = cam.height;
      _wCtrl.text = '${cam.width}';
      _hCtrl.text = '${cam.height}';
    }
  }

  void _applyTypedResolution(StudioController c) {
    final w = int.tryParse(_wCtrl.text.trim());
    final h = int.tryParse(_hCtrl.text.trim());
    if (w != null && h != null && w >= 320 && h >= 240) {
      c.applyCustomResolution(w, h, fullSensor: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cam = c.camera;
    final l = c.look;
    final lenses = c.telemetry.lenses;
    final activeLens = c.activeLens;
    _syncResControllers(cam);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SpectrumHeader(
          c.proMode ? 'Camera, Sensor & Codec' : 'Camera & Quality',
          trailing: _SpectrumQuietIconBtn(
            glyph: SpectrumGlyph.reset,
            tooltip: 'Reset all camera settings',
            onTap: c.resetCamera,
          ),
        ),
        const SizedBox(height: 12),

        // Lens selector (shown in BOTH Simple & Pro whenever phone/demo exposes lenses)
        if (lenses.isNotEmpty) ...[
          Row(
            children: [
              const Expanded(child: _FieldLabel('Lens')),
              if (activeLens != null && activeLens.sensorLabel.isNotEmpty)
                Text(
                  'Sensor ${activeLens.sensorLabel}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: StudioTheme.gray600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: lenses.map((lens) {
              final selected = lens.id == cam.lensId;
              return _SpectrumChip(
                label: lens.label,
                selected: selected,
                onTap: () => c.updateCamera(cam.copyWith(lensId: lens.id)),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
        ],

        // Full Sensor Open-Gate Toggle (available right away for everyone!)
        _SpectrumSwitchRow(
          label: 'Full Sensor (Uncropped Open Gate)',
          value: cam.fullSensor,
          onChanged: c.setFullSensor,
        ),
        const SizedBox(height: 8),

        if (!c.proMode) ...[
          const _FieldLabel('Quality Preset'),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 3.1,
            children: [
              _SpectrumTileBtn(
                label: '1080p HD',
                selected: !cam.fullSensor && cam.width == 1920 && cam.height == 1080,
                onTap: () => c.applyCustomResolution(1920, 1080),
              ),
              _SpectrumTileBtn(
                label: '4K Ultra',
                selected: !cam.fullSensor && cam.width == 3840 && cam.height == 2160,
                onTap: () => c.applyCustomResolution(3840, 2160),
              ),
              _SpectrumTileBtn(
                label: '4:3 Studio',
                selected: !cam.fullSensor && cam.width == 1920 && cam.height == 1440,
                onTap: () => c.applyCustomResolution(1920, 1440),
              ),
              _SpectrumTileBtn(
                label: '9:16 Vertical',
                selected: !cam.fullSensor && cam.width == 1080 && cam.height == 1920,
                onTap: () => c.applyCustomResolution(1080, 1920),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: StudioTheme.borderSubtle),
          const SizedBox(height: 10),
          _SpectrumSwitchRow(
            label: 'Mirror Image',
            value: l.mirror,
            onChanged: (v) =>
                c.updateLook(l.copyWith(mirror: v), clearPreset: false),
          ),
          _SpectrumSwitchRow(
            label: 'Camera Torch',
            value: cam.torch,
            onChanged: (v) => c.updateCamera(cam.copyWith(torch: v)),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Expanded(
                child: Text('Rotation',
                    style:
                        TextStyle(fontSize: 12.5, color: StudioTheme.gray800)),
              ),
              SpectrumPillButton(
                label: '${l.rotationTurns * 90}°',
                onTap: () => c.updateLook(
                  l.copyWith(rotationTurns: (l.rotationTurns + 1) % 4),
                  clearPreset: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _SpectrumSlider(
            label: 'Zoom',
            value: cam.zoom,
            defaultValue: 1.0,
            min: 1.0,
            max: (activeLens?.maxZoom ?? 8.0).clamp(2.0, 12.0),
            display: '${cam.zoom.toStringAsFixed(1)}×',
            onChanged: (v) => c.updateCamera(cam.copyWith(zoom: v)),
            onReset: () => c.updateCamera(cam.copyWith(zoom: 1.0)),
          ),
          const SizedBox(height: 10),
          _ProHintCard(
            text: 'Need custom W×H resolutions, sensor modes, AV1/HEVC, bitrate & manual ISO/Shutter?',
            onSwitchPro: () => c.setProMode(true),
          ),
        ] else ...[
          // PRO MODE — full Camo-grade sensor, custom resolution, codec & manual exposure
          const _FieldLabel('Resolution Presets'),
          const SizedBox(height: 6),
          _SpectrumActionGroup<String>(
            value: cam.fullSensor ? 'full' : '${cam.width}x${cam.height}',
            items: const [
              ('1280x720', '720p'),
              ('1920x1080', '1080p'),
              ('2560x1440', '1440p'),
              ('3840x2160', '4K'),
            ],
            onSelected: (v) {
              final parts = v.split('x');
              c.applyCustomResolution(
                int.parse(parts[0]),
                int.parse(parts[1]),
                fullSensor: false,
              );
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _SpectrumChip(
                label: '4:3 Open Gate',
                selected:
                    cam.fullSensor || (cam.width == 1920 && cam.height == 1440),
                onTap: () => c.setFullSensor(true),
              ),
              _SpectrumChip(
                label: '9:16 Vertical',
                selected:
                    !cam.fullSensor && cam.width == 1080 && cam.height == 1920,
                onTap: () => c.applyCustomResolution(1080, 1920),
              ),
              _SpectrumChip(
                label: '1:1 Square',
                selected:
                    !cam.fullSensor && cam.width == 1080 && cam.height == 1080,
                onTap: () => c.applyCustomResolution(1080, 1080),
              ),
            ],
          ),

          // Real Sensor Modes reported by active lens
          if (activeLens != null && activeLens.supportedSizes.isNotEmpty) ...[
            const SizedBox(height: 12),
            const _FieldLabel('Sensor Native Resolutions'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: activeLens.supportedSizes.map((sz) {
                final selected =
                    !cam.fullSensor && cam.width == sz.$1 && cam.height == sz.$2;
                return _SpectrumChip(
                  label: '${sz.$1}×${sz.$2}',
                  selected: selected,
                  onTap: () =>
                      c.applyCustomResolution(sz.$1, sz.$2, fullSensor: false),
                );
              }).toList(),
            ),
          ],

          // Custom W × H input
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(child: _FieldLabel('Custom Resolution (W × H)')),
              _ParamResetBtn(
                modified: cam.fullSensor || cam.width != 1920 || cam.height != 1080,
                tooltip: 'Reset resolution to 1920×1080',
                onReset: () => c.applyCustomResolution(1920, 1080, fullSensor: false),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _wCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: _spectrumInput('Width'),
                  onSubmitted: (_) => _applyTypedResolution(c),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text('×',
                    style: TextStyle(fontSize: 13, color: StudioTheme.gray600)),
              ),
              Expanded(
                child: TextField(
                  controller: _hCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: _spectrumInput('Height'),
                  onSubmitted: (_) => _applyTypedResolution(c),
                ),
              ),
              const SizedBox(width: 6),
              SpectrumPillButton(
                label: 'Apply',
                onTap: () => _applyTypedResolution(c),
              ),
            ],
          ),

          const SizedBox(height: 14),
          const _FieldLabel('Frame Rate'),
          const SizedBox(height: 6),
          _SpectrumActionGroup<int>(
            value: cam.fps,
            items: const [
              (30, '30 fps'),
              (60, '60 fps'),
            ],
            onSelected: (fps) => c.updateCamera(cam.copyWith(fps: fps)),
          ),
          const SizedBox(height: 12),
          const _FieldLabel('Video Codec'),
          const SizedBox(height: 6),
          _SpectrumActionGroup<String>(
            value: cam.codec,
            items: const [
              ('hevc', 'HEVC'),
              ('av1', 'AV1'),
              ('h264', 'H.264'),
            ],
            onSelected: (codec) => c.updateCamera(cam.copyWith(codec: codec)),
          ),
          const SizedBox(height: 10),
          _SpectrumSlider(
            label: 'Bitrate',
            value: cam.bitrateKbps / 1000.0,
            defaultValue: 14.0,
            min: 2.0,
            max: 50.0,
            display: '${(cam.bitrateKbps / 1000.0).round()} Mbps',
            onChanged: (v) =>
                c.updateCamera(cam.copyWith(bitrateKbps: (v * 1000).round())),
            onReset: () => c.updateCamera(cam.copyWith(bitrateKbps: 14000)),
          ),

          const SizedBox(height: 12),
          const Divider(height: 1, color: StudioTheme.borderSubtle),
          const SizedBox(height: 12),
          const _FieldLabel('Framing & Sensor Controls'),
          const SizedBox(height: 6),
          _SpectrumSwitchRow(
            label: 'Mirror Image',
            value: l.mirror,
            onChanged: (v) =>
                c.updateLook(l.copyWith(mirror: v), clearPreset: false),
          ),
          _SpectrumSwitchRow(
            label: 'Auto Exposure',
            value: cam.autoExposure,
            onChanged: (v) => c.updateCamera(cam.copyWith(autoExposure: v)),
          ),
          _SpectrumSwitchRow(
            label: 'Auto Focus',
            value: cam.autoFocus,
            onChanged: (v) => c.updateCamera(cam.copyWith(autoFocus: v)),
          ),
          _SpectrumSwitchRow(
            label: 'Camera Torch',
            value: cam.torch,
            onChanged: (v) => c.updateCamera(cam.copyWith(torch: v)),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text('Rotation',
                    style:
                        TextStyle(fontSize: 12.5, color: StudioTheme.gray800)),
              ),
              SpectrumPillButton(
                label: '${l.rotationTurns * 90}°',
                onTap: () => c.updateLook(
                  l.copyWith(rotationTurns: (l.rotationTurns + 1) % 4),
                  clearPreset: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SpectrumSlider(
            label: 'Zoom',
            value: cam.zoom,
            defaultValue: 1.0,
            min: 1.0,
            max: (activeLens?.maxZoom ?? 8.0).clamp(2.0, 12.0),
            display: '${cam.zoom.toStringAsFixed(1)}×',
            onChanged: (v) => c.updateCamera(cam.copyWith(zoom: v)),
            onReset: () => c.updateCamera(cam.copyWith(zoom: 1.0)),
          ),
          _SpectrumSlider(
            label: 'ISO',
            value: cam.iso.toDouble(),
            defaultValue: 200.0,
            isModified: !cam.autoExposure,
            min: 50,
            max: 3200,
            display: cam.autoExposure ? 'Auto' : '${cam.iso}',
            onChanged: (v) => c.updateCamera(
                cam.copyWith(autoExposure: false, iso: v.round())),
            onReset: () =>
                c.updateCamera(cam.copyWith(autoExposure: true, iso: 200)),
          ),
          _SpectrumSlider(
            label: 'Shutter',
            value: cam.shutterUs.toDouble(),
            defaultValue: 16666.0,
            isModified: !cam.autoExposure,
            min: 500,
            max: 33333,
            display: cam.autoExposure
                ? 'Auto'
                : '1/${(1000000 / cam.shutterUs).round()}s',
            onChanged: (v) => c.updateCamera(
                cam.copyWith(autoExposure: false, shutterUs: v.round())),
            onReset: () => c.updateCamera(
                cam.copyWith(autoExposure: true, shutterUs: 16666)),
          ),
          _SpectrumSlider(
            label: 'Focus',
            value: cam.focusDistance,
            defaultValue: 0.0,
            isModified: !cam.autoFocus,
            min: 0.0,
            max: 10.0,
            display: cam.autoFocus
                ? 'AF'
                : '${cam.focusDistance.toStringAsFixed(1)} D',
            onChanged: (v) => c.updateCamera(
                cam.copyWith(autoFocus: false, focusDistance: v)),
            onReset: () => c.updateCamera(
                cam.copyWith(autoFocus: true, focusDistance: 0.0)),
          ),
        ],
      ],
    );
  }
}

class _ScopesSection extends StatelessWidget {
  const _ScopesSection({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l = c.look;
    final t = c.telemetry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SpectrumHeader('Scopes & Telemetry'),
        const SizedBox(height: 10),
        _SpectrumSwitchRow(
          label: 'Rule of Thirds Grid',
          value: c.showGrid,
          onChanged: (_) => c.toggleGrid(),
        ),
        _SpectrumSwitchRow(
          label: 'Focus Peaking',
          value: l.peaking > 0.01,
          onChanged: (v) => c.updateLook(
            l.copyWith(peaking: v ? 0.75 : 0.0),
            clearPreset: false,
          ),
        ),
        _SpectrumSwitchRow(
          label: 'Highlight Zebra (92%)',
          value: l.zebra > 0.01,
          onChanged: (v) => c.updateLook(
            l.copyWith(zebra: v ? 0.92 : 0.0),
            clearPreset: false,
          ),
        ),
        const SizedBox(height: 14),
        const Divider(height: 1, color: StudioTheme.borderSubtle),
        const SizedBox(height: 14),
        const _FieldLabel('Pipeline Status'),
        const SizedBox(height: 8),
        _SpectrumWell(
          children: [
            _StatRow('GPU Backend', t.gpuBackend.isEmpty ? 'cpu' : t.gpuBackend),
            _StatRow('Transport', t.mode),
            _StatRow('Resolution', '${t.width} × ${t.height}'),
            _StatRow('Frame Rate', '${t.fps.toStringAsFixed(1)} fps'),
            _StatRow('Latency (RTT)', '${t.rttMs.toStringAsFixed(1)} ms'),
            _StatRow('Bitrate', '${t.bitrateMbps.toStringAsFixed(1)} Mbps'),
            _StatRow('Dropped', '${t.framesDropped}'),
          ],
        ),
      ],
    );
  }
}

class _OutputSection extends StatelessWidget {
  const _OutputSection({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final v = c.env.vcam;
    final active = c.telemetry.vcamActive;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SpectrumHeader('Virtual Camera Output'),
        const SizedBox(height: 8),
        const Text(
          'Streams your graded video as a native "OpenCam" webcam into OBS, Zoom, Discord, Meet, and browsers.',
          style: TextStyle(
              fontSize: 12, color: StudioTheme.gray700, height: 1.45),
        ),
        const SizedBox(height: 14),
        SpectrumPillButton(
          label: active ? 'Stop Virtual Camera' : 'Start Virtual Camera',
          glyph: active ? SpectrumGlyph.stop : SpectrumGlyph.broadcast,
          primary: true,
          expanded: true,
          onTap: c.toggleVcam,
        ),
        const SizedBox(height: 14),
        _SpectrumWell(
          children: [
            Row(
              children: [
                SpectrumIcon(
                  v.ready ? SpectrumGlyph.check : SpectrumGlyph.info,
                  size: 15,
                  color: v.ready
                      ? StudioTheme.positiveBright
                      : StudioTheme.notice,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    v.ready
                        ? 'Driver ready (${v.os.toUpperCase()})'
                        : 'One-time driver setup (${v.os.toUpperCase()})',
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              v.summary.isNotEmpty
                  ? v.summary
                  : 'Virtual camera driver ready.',
              style: const TextStyle(
                  fontSize: 12, color: StudioTheme.gray700, height: 1.4),
            ),
            if (v.setupCommand.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: StudioTheme.gray50,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: StudioTheme.borderSubtle),
                ),
                child: SelectableText(
                  v.setupCommand,
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(height: 8),
              SpectrumPillButton(
                label: 'Copy Command',
                glyph: SpectrumGlyph.copy,
                onTap: () =>
                    Clipboard.setData(ClipboardData(text: v.setupCommand)),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _ProHintCard extends StatelessWidget {
  const _ProHintCard({required this.text, required this.onSwitchPro});
  final String text;
  final VoidCallback onSwitchPro;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: StudioTheme.gray75,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: StudioTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: const TextStyle(
              fontSize: 11.5,
              color: StudioTheme.gray700,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          SpectrumPillButton(
            label: 'Switch to Pro Controls',
            onTap: onSwitchPro,
          ),
        ],
      ),
    );
  }
}

/// Adobe Spectrum 2 section title with hairline bottom rule.
class _SpectrumHeader extends StatelessWidget {
  const _SpectrumHeader(this.title, {this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: StudioTheme.borderSubtle)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: StudioTheme.gray900,
                letterSpacing: -0.15,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: StudioTheme.gray700,
        ),
      );
}

class _ParamResetBtn extends StatelessWidget {
  const _ParamResetBtn({
    required this.modified,
    required this.tooltip,
    required this.onReset,
  });

  final bool modified;
  final String tooltip;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        hoverColor: StudioTheme.gray200,
        onTap: onReset,
        child: SizedBox(
          width: 22,
          height: 22,
          child: Center(
            child: SpectrumIcon(
              SpectrumGlyph.reset,
              size: 12.5,
              color: modified
                  ? StudioTheme.gray800
                  : StudioTheme.gray500.withValues(alpha: 0.45),
            ),
          ),
        ),
      ),
    );
  }
}

/// Authentic Adobe Spectrum 2 slider with visible per-parameter Reset icon.
class _SpectrumSlider extends StatelessWidget {
  const _SpectrumSlider({
    required this.label,
    required this.value,
    required this.defaultValue,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
    required this.onReset,
    this.isModified,
  });

  final String label;
  final double value;
  final double defaultValue;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;
  final bool? isModified;

  @override
  Widget build(BuildContext context) {
    final modified = isModified ?? (value - defaultValue).abs() > 0.005;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    color: StudioTheme.gray700,
                  ),
                ),
              ),
              GestureDetector(
                onDoubleTap: onReset,
                child: Text(
                  display,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: modified ? FontWeight.w600 : FontWeight.w400,
                    color:
                        modified ? StudioTheme.gray900 : StudioTheme.gray700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _ParamResetBtn(
                modified: modified,
                tooltip: 'Reset $label',
                onReset: onReset,
              ),
            ],
          ),
          SizedBox(
            height: 24,
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

/// Authentic Adobe Spectrum 2 joined segmented ActionGroup.
class _SpectrumActionGroup<T> extends StatelessWidget {
  const _SpectrumActionGroup({
    required this.value,
    required this.items,
    required this.onSelected,
  });

  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: StudioTheme.gray200,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: StudioTheme.borderControl),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Container(width: 1, color: StudioTheme.borderControl),
            Expanded(
              child: InkWell(
                onTap: () => onSelected(items[i].$1),
                child: Container(
                  alignment: Alignment.center,
                  color: items[i].$1 == value
                      ? StudioTheme.blueAccent
                      : Colors.transparent,
                  child: Text(
                    items[i].$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: items[i].$1 == value
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: items[i].$1 == value
                          ? StudioTheme.gray900
                          : StudioTheme.gray800,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpectrumChip extends StatelessWidget {
  const _SpectrumChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? StudioTheme.blueAccent : StudioTheme.gray200,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: selected
                ? StudioTheme.blueAccentHover
                : StudioTheme.borderControl,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? StudioTheme.gray900 : StudioTheme.gray800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _SpectrumTileBtn extends StatelessWidget {
  const _SpectrumTileBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? StudioTheme.blueAccent : StudioTheme.gray200,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: selected
                ? StudioTheme.blueAccentHover
                : StudioTheme.borderControl,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? StudioTheme.gray900 : StudioTheme.gray800,
          ),
        ),
      ),
    );
  }
}

/// Adobe Spectrum 2 preset swatch tile (Lightroom style).
class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.name,
    required this.swatch,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final Color swatch;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? StudioTheme.gray300 : StudioTheme.gray200,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: selected
                ? StudioTheme.blueAccentHover
                : StudioTheme.borderSubtle,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: swatch,
                border: Border.all(color: Colors.white24, width: 0.75),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? StudioTheme.gray900 : StudioTheme.gray800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Adobe Spectrum 2 toggle switch row.
class _SpectrumSwitchRow extends StatelessWidget {
  const _SpectrumSwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style:
                    const TextStyle(fontSize: 12.5, color: StudioTheme.gray800),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 30,
              height: 16,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: value ? StudioTheme.blueAccent : StudioTheme.gray300,
                border: Border.all(
                  color: value
                      ? StudioTheme.blueAccentHover
                      : StudioTheme.gray500,
                ),
              ),
              child: Align(
                alignment:
                    value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: StudioTheme.gray900,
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

/// Adobe Spectrum 2 signature Pill Button (primary accent blue or secondary hairline outline).
class SpectrumPillButton extends StatelessWidget {
  const SpectrumPillButton({
    super.key,
    required this.label,
    this.glyph,
    this.primary = false,
    this.expanded = false,
    required this.onTap,
  });

  final String label;
  final SpectrumGlyph? glyph;
  final bool primary;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final child = Material(
      color: primary ? StudioTheme.blueAccent : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        hoverColor:
            primary ? StudioTheme.blueAccentHover : StudioTheme.gray200,
        onTap: onTap,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: primary
                ? null
                : Border.all(color: StudioTheme.gray500, width: 1.5),
          ),
          child: Row(
            mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (glyph != null) ...[
                SpectrumIcon(
                  glyph!,
                  size: 14,
                  color: StudioTheme.gray900,
                ),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: primary ? StudioTheme.gray900 : StudioTheme.gray800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return expanded ? SizedBox(width: double.infinity, child: child) : child;
  }
}

class _SpectrumHeaderPill extends StatelessWidget {
  const _SpectrumHeaderPill({
    required this.glyph,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final SpectrumGlyph glyph;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? activeColor : StudioTheme.gray200,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active ? activeColor : StudioTheme.borderControl,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SpectrumIcon(
                glyph,
                size: 14,
                color: active ? StudioTheme.gray900 : StudioTheme.gray700,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active ? StudioTheme.gray900 : StudioTheme.gray800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpectrumQuietIconBtn extends StatelessWidget {
  const _SpectrumQuietIconBtn({
    required this.glyph,
    required this.tooltip,
    required this.onTap,
  });

  final SpectrumGlyph glyph;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        hoverColor: StudioTheme.gray200,
        onTap: onTap,
        child: SizedBox(
          width: 28,
          height: 28,
          child: Center(
            child: SpectrumIcon(glyph, size: 15, color: StudioTheme.gray700),
          ),
        ),
      ),
    );
  }
}

class _SpectrumListRow extends StatelessWidget {
  const _SpectrumListRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? StudioTheme.blueAccentSoft : StudioTheme.gray200,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: selected
                ? StudioTheme.blueAccentHover
                : StudioTheme.borderSubtle,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600)),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 11, color: StudioTheme.gray700)),
                ],
              ),
            ),
            const SpectrumIcon(SpectrumGlyph.chevronRight,
                size: 14, color: StudioTheme.gray700),
          ],
        ),
      ),
    );
  }
}

class _SpectrumWell extends StatelessWidget {
  const _SpectrumWell({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StudioTheme.gray75,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: StudioTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(label,
              style: const TextStyle(fontSize: 12, color: StudioTheme.gray700)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: StudioTheme.gray800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

InputDecoration _spectrumInput(String hint) => InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: StudioTheme.gray600, fontSize: 12),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      filled: true,
      fillColor: StudioTheme.gray75,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: StudioTheme.borderControl),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: StudioTheme.borderControl),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide:
            const BorderSide(color: StudioTheme.blueAccentHover, width: 1.5),
      ),
    );
