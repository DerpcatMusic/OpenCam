import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'controller.dart';
import 'theme.dart';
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
      builder: (context, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape):
              _controller.closePanel,
          const SingleActivator(LogicalKeyboardKey.keyH, control: true):
              _controller.toggleHud,
          const SingleActivator(LogicalKeyboardKey.keyG, control: true):
              _controller.toggleGrid,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                StudioViewfinder(controller: _controller),
                StudioHud(controller: _controller),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
