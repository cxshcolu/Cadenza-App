import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';

const _kAudioExts = {'mp3', 'flac', 'm4a', 'wav', 'ogg', 'opus', 'aac'};

class LocalMusicController extends Notifier<List<SongItem>> {
  @override
  List<SongItem> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final paths = prefs.getStringList('local_music_paths') ?? const [];
    state = paths
        .where((path) => File(path).existsSync())
        .map(_songFromPath)
        .toList();
  }

  Future<int> pickAudioFiles() async {
    final res = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: _kAudioExts.toList(),
    );
    if (res == null || res.files.isEmpty) return 0;
    final existing = state.map((s) => s.localPath).whereType<String>().toSet();
    final added = <SongItem>[];
    for (final f in res.files) {
      final path = f.path;
      if (path != null && path.isNotEmpty && existing.add(path)) {
        added.add(_songFromPath(path));
      }
    }
    if (added.isEmpty) return 0;
    state = [...added, ...state];
    await _save();
    return added.length;
  }

  Future<void> removeTrack(String path) async {
    state = state.where((s) => s.localPath != path).toList();
    await _save();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'local_music_paths',
      state.map((s) => s.localPath).whereType<String>().toList(),
    );
  }

  SongItem _songFromPath(String path) {
    final base = p.basenameWithoutExtension(path).trim();
    String artist = 'Local file';
    String title = base;
    final parts = base.split(' - ');
    if (parts.length >= 2) {
      artist = parts.first.trim();
      title = parts.sublist(1).join(' - ').trim();
    }
    return SongItem(
      id: 'local:${path.hashCode}',
      title: title.isEmpty ? base : title,
      artist: artist,
      thumbnail: '',
      localPath: path,
    );
  }
}

final localMusicProvider = NotifierProvider<LocalMusicController, List<SongItem>>(
  LocalMusicController.new,
);
