import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

class ConnectivityService {
  final Connectivity _connectivity = Connectivity();
  final StreamController<bool> _connectionChangeController =
      StreamController<bool>.broadcast();
  final StreamController<List<ConnectivityResult>> _transportChangeController =
      StreamController<List<ConnectivityResult>>.broadcast();

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _hasConnection = true;
  String _lastTransportSignature = '';

  ConnectivityService() {
    _init();
  }

  bool get hasConnection => _hasConnection;
  Stream<bool> get onConnectivityChanged => _connectionChangeController.stream;
  Stream<List<ConnectivityResult>> get onTransportChanged =>
      _transportChangeController.stream;

  Future<void> _init() async {
    final result = await _connectivity.checkConnectivity();
    _checkStatus(result);
    _connectivitySub = _connectivity.onConnectivityChanged.listen(_checkStatus);
  }

  void _checkStatus(List<ConnectivityResult> results) {
    final connected = results.any((r) =>
        r == ConnectivityResult.mobile ||
        r == ConnectivityResult.wifi ||
        r == ConnectivityResult.ethernet ||
        r == ConnectivityResult.vpn);

    final signature = results.map((r) => r.name).toList()..sort();
    final sigStr = signature.join(',');

    if (_hasConnection != connected) {
      _hasConnection = connected;
      if (!_connectionChangeController.isClosed) {
        _connectionChangeController.add(_hasConnection);
      }
    }

    if (sigStr != _lastTransportSignature) {
      final hadPrev = _lastTransportSignature.isNotEmpty;
      _lastTransportSignature = sigStr;
      if (hadPrev && connected && !_transportChangeController.isClosed) {
        _transportChangeController.add(results);
      }
    }
  }

  void dispose() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _connectionChangeController.close();
    _transportChangeController.close();
  }
}
