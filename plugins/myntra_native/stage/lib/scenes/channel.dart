import '../scene.dart';

final class ChannelScene extends Scene {
  ChannelScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'open': (_) async {
      final channel = await native.channels.open();
      return {'address': channel.address};
    },
  };
}
