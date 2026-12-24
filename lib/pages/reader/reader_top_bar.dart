part of '../reader_page.dart';

/// Sliding top bar with back button and chapter title.
class _ReaderTopBar extends StatelessWidget {
  final bool showToolbar;
  final String chapterName;
  final double slideOffset;
  final VoidCallback onBack;
  final bool isBookmarked;
  final VoidCallback? onToggleBookmark;
  final bool isRefreshing;
  final VoidCallback? onRefresh;
  final bool quickPairingActive;
  final VoidCallback? onToggleQuickPairing;
  final VoidCallback? onOpenImageViewer;
  final bool isImageFavorited;
  final bool isFavoritingImage;
  final VoidCallback? onToggleFavoriteImage;
  final VoidCallback? onLongPressFavoriteImage;

  const _ReaderTopBar({
    required this.showToolbar,
    required this.chapterName,
    required this.slideOffset,
    required this.onBack,
    this.isBookmarked = false,
    this.onToggleBookmark,
    this.isRefreshing = false,
    this.onRefresh,
    this.quickPairingActive = false,
    this.onToggleQuickPairing,
    this.onOpenImageViewer,
    this.isImageFavorited = false,
    this.isFavoritingImage = false,
    this.onToggleFavoriteImage,
    this.onLongPressFavoriteImage,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !showToolbar,
        child: AnimatedSlide(
          duration: adaptiveDuration(
            context,
            const Duration(milliseconds: 200),
          ),
          curve: adaptiveCurve(context, Curves.easeOutCubic),
          offset: Offset(0, showToolbar ? 0 : -slideOffset),
          child: Container(
            color: ReaderChrome.surface,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.arrow_back,
                        color: ReaderChrome.onSurface,
                      ),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      onPressed: onBack,
                    ),
                    Expanded(
                      child: Text(
                        chapterName,
                        style: const TextStyle(
                          color: ReaderChrome.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (onToggleBookmark != null)
                      IconButton(
                        key: const ValueKey('reader-bookmark-btn'),
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                          color: isBookmarked
                              ? Colors.amberAccent
                              : ReaderChrome.onSurface,
                        ),
                        tooltip: isBookmarked
                            ? AppLocalizations.of(context)!.bookmarkRemove
                            : AppLocalizations.of(context)!.bookmarkAdd,
                        onPressed: onToggleBookmark,
                      ),
                    if (onOpenImageViewer != null)
                      IconButton(
                        key: const ValueKey('reader-open-image-viewer-btn'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.photo_outlined,
                          color: ReaderChrome.onSurface,
                        ),
                        tooltip: AppLocalizations.of(
                          context,
                        )!.readerOpenImageViewer,
                        onPressed: onOpenImageViewer,
                      ),
                    if (onToggleQuickPairing != null)
                      IconButton(
                        key: const ValueKey('reader-quick-pairing-btn'),
                        visualDensity: VisualDensity.compact,
                        icon: DoublePageIcon(
                          size: 22,
                          color: quickPairingActive
                              ? Theme.of(context).colorScheme.primary
                              : ReaderChrome.onSurface,
                        ),
                        tooltip: AppLocalizations.of(
                          context,
                        )!.readerCustomSpreadTooltip,
                        onPressed: onToggleQuickPairing,
                      ),
                    if (onRefresh != null)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: isRefreshing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: ReaderChrome.onSurface,
                                ),
                              )
                            : const Icon(
                                Icons.refresh,
                                color: ReaderChrome.onSurface,
                              ),
                        tooltip: AppLocalizations.of(context)!.readerRefresh,
                        onPressed: isRefreshing ? null : onRefresh,
                      ),
                    if (onToggleFavoriteImage != null)
                      GestureDetector(
                        onLongPress: isFavoritingImage
                            ? null
                            : onLongPressFavoriteImage,
                        child: IconButton(
                          key: const ValueKey('reader-favorite-image-btn'),
                          visualDensity: VisualDensity.compact,
                          icon: isFavoritingImage
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: ReaderChrome.onSurface,
                                  ),
                                )
                              : Icon(
                                  isImageFavorited
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  color: isImageFavorited
                                      ? const Color(0xFFFF6B8B)
                                      : ReaderChrome.onSurface,
                                ),
                          tooltip: isImageFavorited
                              ? AppLocalizations.of(
                                  context,
                                )!.readerFavoriteImageRemove
                              : AppLocalizations.of(
                                  context,
                                )!.readerFavoriteImageAdd,
                          onPressed: isFavoritingImage
                              ? null
                              : onToggleFavoriteImage,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
