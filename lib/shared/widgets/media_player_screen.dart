import 'dart:math';

import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../utils/download_helper.dart';

/// 動画・音声を再生するフルスクリーンプレーヤー。
///
/// [isAudio] = true のとき音声専用UIを表示する。
class MediaPlayerScreen extends StatefulWidget {
  final String url;
  final String title;
  final bool isAudio;

  const MediaPlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.isAudio = false,
  });

  @override
  State<MediaPlayerScreen> createState() => _MediaPlayerScreenState();
}

class _MediaPlayerScreenState extends State<MediaPlayerScreen> {
  late VideoPlayerController _vpc;
  ChewieController? _chewieController;

  @override
  void initState() {
    super.initState();
    _vpc = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _vpc.initialize().then((_) {
      if (!mounted) return;
      setState(() {
        _chewieController = ChewieController(
          videoPlayerController: _vpc,
          autoPlay: true,
          looping: false,
          // 音声の場合は縦長にならないよう固定比率
          aspectRatio: widget.isAudio ? 1.0 : _vpc.value.aspectRatio,
          // 音声の場合は映像エリアにアイコンを表示するため placeholder を使用
          placeholder: widget.isAudio
              ? _AudioBackground(title: widget.title)
              : null,
        );
      });
    });
  }

  @override
  void dispose() {
    _chewieController?.dispose();
    _vpc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final popupBg = theme.colorScheme.surface;
    final popupOn = theme.colorScheme.onSurface;

    return Scaffold(
      backgroundColor: Colors.black,
      // AppBar の分だけ本文が下にずれないよう、画面全体に広げて中央に置く。
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          widget.title,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          PopupMenuButton<String>(
            color: popupBg,
            icon: const Icon(Icons.more_vert, color: Colors.white),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            elevation: 8,
            offset: const Offset(0, 8),
            onSelected: (v) {
              if (v == 'download') {
                downloadWithFeedback(
                  context,
                  url: widget.url,
                  fileName: widget.title,
                );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'download',
                child: Row(
                  children: [
                    Icon(Icons.download_rounded, color: popupOn, size: 20),
                    const SizedBox(width: 12),
                    Text(
                      'ダウンロード',
                      style: TextStyle(color: popupOn, fontSize: 16),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _chewieController != null
          ? _buildScreenCentered(
              widget.isAudio
                  ? _buildAudioPlayer()
                  : AspectRatio(
                      aspectRatio: _vpc.value.aspectRatio,
                      child: Chewie(controller: _chewieController!),
                    ),
            )
          : const Center(child: CircularProgressIndicator(color: Colors.white)),
    );
  }

  Widget _buildScreenCentered(Widget child) {
    // extendBodyBehindAppBar により、AppBar の高さも padding.top に含まれる。
    return Builder(
      builder: (context) => CustomSingleChildLayout(
        delegate: _ScreenCenterDelegate(MediaQuery.paddingOf(context)),
        // Chewie の操作ボタンはプレーヤーの位置に関係なく padding の分だけ内側へずれるため、
        // 避け終えた padding を渡さない（全画面表示は別ルートなので影響しない）。
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          removeTop: true,
          removeRight: true,
          removeBottom: true,
          child: child,
        ),
      ),
    );
  }

  Widget _buildAudioPlayer() {
    // 横向きの画面では、タイトルが2行になると高さが足りなくなりうる。
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.audiotrack, size: 96, color: Colors.white54),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              widget.title,
              style: const TextStyle(color: Colors.white, fontSize: 16),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 32),
          SizedBox(height: 120, child: Chewie(controller: _chewieController!)),
        ],
      ),
    );
  }
}

/// 子を画面全体の中央に置きつつ、[padding]（AppBar やナビゲーションバー）とは重ねない。
///
/// SafeArea + Center では上下の余白の差だけ中央からずれ、単に画面全体の中央に置くと
/// 縦長動画の操作ボタンが AppBar の下に隠れるため、はみ出す場合だけ内側へ寄せる。
class _ScreenCenterDelegate extends SingleChildLayoutDelegate {
  final EdgeInsets padding;
  const _ScreenCenterDelegate(this.padding);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(padding);

  // num.clamp は、子が領域いっぱいのときに浮動小数点誤差で下限 > 上限となると
  // 例外を投げるため、min / max で丸める。
  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    max(
      padding.left,
      min(
        (size.width - childSize.width) / 2,
        size.width - padding.right - childSize.width,
      ),
    ),
    max(
      padding.top,
      min(
        (size.height - childSize.height) / 2,
        size.height - padding.bottom - childSize.height,
      ),
    ),
  );

  @override
  bool shouldRelayout(_ScreenCenterDelegate oldDelegate) =>
      padding != oldDelegate.padding;
}

class _AudioBackground extends StatelessWidget {
  final String title;
  const _AudioBackground({required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      child: Center(
        child: Icon(Icons.audiotrack, size: 64, color: Colors.white24),
      ),
    );
  }
}
