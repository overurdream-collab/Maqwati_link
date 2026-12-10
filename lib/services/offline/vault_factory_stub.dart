import 'package:sembast/sembast.dart';

DatabaseFactory get financialDatabaseFactory =>
    throw UnsupportedError('Local financial storage unavailable');
Future<String> financialDatabasePath(String name) async =>
    throw UnsupportedError('Local financial storage unavailable');
