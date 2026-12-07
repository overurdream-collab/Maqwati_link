import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

DatabaseFactory get financialDatabaseFactory => databaseFactoryIo;
Future<String> financialDatabasePath(String name) async {
  final base = await getApplicationSupportDirectory();
  final directory = Directory(path.join(base.path, 'financial_vault'));
  await directory.create(recursive: true);
  return path.join(directory.path, name);
}
