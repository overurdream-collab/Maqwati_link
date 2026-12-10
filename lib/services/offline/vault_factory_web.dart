import 'package:sembast/sembast.dart';
import 'package:sembast_web/sembast_web.dart';

DatabaseFactory get financialDatabaseFactory => databaseFactoryWeb;
Future<String> financialDatabasePath(String name) async => name;
