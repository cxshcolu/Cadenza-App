class SongItem {
  final String id;
  final String title;
  final String artist;
  final String? artistId;
  final String? album;
  final String? albumId;
  final int? durationSecs;
  final String thumbnail;
  final bool explicit;
  final String? localPath;

  const SongItem({
    required this.id,
    required this.title,
    required this.artist,
    this.artistId,
    this.album,
    this.albumId,
    this.durationSecs,
    required this.thumbnail,
    this.explicit = false,
    this.localPath,
  });

  bool get isLocal => localPath != null && localPath!.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SongItem &&
          other.id == id &&
          other.title == title &&
          other.artist == artist &&
          other.localPath == localPath);

  @override
  int get hashCode => Object.hash(id, title, artist, localPath);

  String get formattedDuration {
    final s = durationSecs;
    if (s == null || s <= 0) return '';
    final m = s ~/ 60;
    final r = s % 60;
    return '$m:${r.toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'artistId': artistId,
        'album': album,
        'albumId': albumId,
        'durationSecs': durationSecs,
        'thumbnail': thumbnail,
        'explicit': explicit,
        'localPath': localPath,
      };

  factory SongItem.fromJson(Map<String, dynamic> json) => SongItem(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        artist: (json['artist'] ?? '').toString(),
        artistId: json['artistId'] as String?,
        album: json['album'] as String?,
        albumId: json['albumId'] as String?,
        durationSecs: (json['durationSecs'] as num?)?.toInt(),
        thumbnail: (json['thumbnail'] ?? '').toString(),
        explicit: json['explicit'] == true,
        localPath: json['localPath'] as String?,
      );
}
