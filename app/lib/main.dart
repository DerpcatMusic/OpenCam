import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'theme.dart';
import 'widgets/phone_view.dart';
import 'widgets/studio_dock.dart';
import 'widgets/viewfinder.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OpenCamApp());
}

class OpenCamApp extends StatelessWidget {
  const OpenCamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OpenCam',
      debugShowCheckedModeBanner: false,
      theme: StudioTheme.dark(),
      home: const StudioPage(),
    );
  }
}

class StudioPage extends StatefulWidget {
  const StudioPage({super.key});

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  final _controller = StudioController();

  @override
  void initState() {
    super.initState();
    _controller.init();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        if (_controller.role == AppRole.phone) {
          return PhoneCameraView(controller: _controller);
        }
        return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape):
              _controller.closePanel,
          const SingleActivator(LogicalKeyboardKey.keyG, control: true):
              _controller.toggleGrid,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  if (wide) {
                    return Column(
                      children: [
                        StudioTopBar(controller: _controller),
                        Expanded(
                          child: Row(
                            children: [
                              StudioVerticalRail(controller: _controller),
                              StudioInspectorPanel(controller: _controller),
                              Expanded(
                                child:
                                    StudioViewfinder(controller: _controller),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      StudioTopBar(controller: _controller),
                      Expanded(
                        child: StudioViewfinder(controller: _controller),
                      ),
                      if (_controller.activeTab != null)
                        SizedBox(
                          height: 290,
                          width: double.infinity,
                          child: StudioInspectorPanel(
                            controller: _controller,
                            compact: true,
                          ),
                        ),
                      StudioMobileNav(controller: _controller),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      },
    );
  }
}
