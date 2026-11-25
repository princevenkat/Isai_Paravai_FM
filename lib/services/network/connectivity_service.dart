import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

class ConnectivityService {
  final Connectivity _connectivity = Connectivity();
  final StreamController<bool> _connectionChangeController =
      StreamController<bool>.broadcast();

  bool _hasConnection = true;

  ConnectivityService() {
    _init();
  }

  bool get hasConnection => _hasConnection;
  Stream<bool> get onConnectivityChanged => _connectionChangeController.stream;

  Future<void> _init() async {
    final result = await _connectivity.checkConnectivity();
    _checkStatus(result);
    _connectivity.onConnectivityChanged.listen(_checkStatus);
  }

  void _checkStatus(List<ConnectivityResult> results) {
    final connected = results.any((r) =>
        r == ConnectivityResult.mobile ||
        r == ConnectivityResult.wifi ||
        r == ConnectivityResult.ethernet);
    if (_hasConnection != connected) {
      _hasConnection = connected;
      _connectionChangeController.add(_hasConnection);
    }
  }

  void dispose() {
    _connectionChangeController.close();
  }
}
