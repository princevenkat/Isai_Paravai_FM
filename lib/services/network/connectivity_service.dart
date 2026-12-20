import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

class ConnectivityService {
  final Connectivity _connectivity;
  final StreamController<bool> _connectionChangeController =
      StreamController<bool>.broadcast();
  final StreamController<List<ConnectivityResult>> _transportChangeController =
      StreamController<List<ConnectivityResult>>.broadcast();

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _hasConnection = true;
  bool _disposed = false;
  String _lastTransportSignature = '';

  ConnectivityService({Connectivity? connectivity})
      : _connectivity = connectivity ?? Connectivity() {
    _init();
  }

  bool get hasConnection => _hasConnection;
  Stream<bool> get onConnectivityChanged => _connectionChangeController.stream;
  Stream<List<ConnectivityResult>> get onTransportChanged =>
      _transportChangeController.stream;

  Future<void> _init() async {
    try {
      final result = await _connectivity.checkConnectivity();
      if (_disposed) return;
      _checkStatus(result);
      _connectivitySub =
          _connectivity.onConnectivityChanged.listen(_checkStatus);
    } catch (_) {}
  }

  void _checkStatus(List<ConnectivityResult> results) {
    if (_disposed) return;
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
    if (_disposed) return;
    _disposed = true;
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _connectionChangeController.close();
    _transportChangeController.close();
  }
}
