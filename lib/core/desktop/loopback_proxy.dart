import 'dart:io';

class LoopbackProxy {
  const LoopbackProxy(this.port);

  final int port;

  bool get isValid => port >= 1 && port <= 65535;
  String get url => 'http://127.0.0.1:$port';

  Map<String, String> get environment => {
    'HTTP_PROXY': url,
    'HTTPS_PROXY': url,
    'ALL_PROXY': url,
    'NO_PROXY': 'localhost,127.0.0.1,::1',
  };

  static Future<bool> isListening(int port) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }
}
