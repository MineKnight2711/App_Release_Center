part of '../home_view.dart';

bool _apiMonitorDialogVisible = false;

Future<void> showApiMonitorDialog(
  BuildContext context, {
  String? initialUrl,
}) async {
  if (Get.isRegistered<AppShellController>()) {
    Get.find<AppShellController>().openTool(
      'apiMonitor',
      apiMonitorUrl: initialUrl,
    );
    return;
  }

  // Standalone fallback on macOS/Linux when desktop shell is not mounted.
  if (!Platform.isWindows && Get.isRegistered<ApiMonitorService>()) {
    final service = Get.find<ApiMonitorService>();
    if (initialUrl != null && initialUrl.trim().isNotEmpty) {
      service.dashboardUrl.value = initialUrl.trim();
    }
    await service.openDashboard();
    return;
  }

  if (_apiMonitorDialogVisible) return;
  _apiMonitorDialogVisible = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'API Monitor',
      barrierColor: Colors.black.withValues(alpha: 0.66),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => _ApiMonitorWorkspace(
        initialUrl:
            initialUrl ??
            Get.find<ApiMonitorService>().dashboardUrl.value.trim(),
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final reduceMotion =
            MediaQuery.maybeOf(context)?.disableAnimations ?? false;
        if (reduceMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  } finally {
    _apiMonitorDialogVisible = false;
  }
}

/// Embedded API Monitor webview workspace supporting both Windows (`webview_windows`)
/// and macOS (`webview_flutter` WKWebView) directly inside the shell frame,
/// while preserving secondary actions to open a standalone OS window or browser.
class _ApiMonitorWorkspace extends StatefulWidget {
  const _ApiMonitorWorkspace({
    required this.initialUrl,
    this.embedded = false,
    this.onClose,
  });

  final String initialUrl;
  final bool embedded;
  final VoidCallback? onClose;

  @override
  State<_ApiMonitorWorkspace> createState() => _ApiMonitorWorkspaceState();
}

class _ApiMonitorWorkspaceState extends State<_ApiMonitorWorkspace> {
  WebviewController? _windowsController;
  wf.WebViewController? _appleController;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  late final TextEditingController _urlController;
  Worker? _shellUrlWorker;

  bool _windowsInitCalled = false;
  bool _isInitialized = false;
  bool _isLoading = true;
  bool _canGoBack = false;
  bool _canGoForward = false;
  String? _errorMessage;
  String _currentUrl = '';
  String _documentTitle = 'Gden API Monitor';

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.initialUrl;
    _urlController = TextEditingController(text: _currentUrl);
    if (widget.embedded && Get.isRegistered<AppShellController>()) {
      final shell = Get.find<AppShellController>();
      _shellUrlWorker = ever<int>(shell.apiMonitorOpenNonce, (_) {
        final next = shell.apiMonitorInitialUrl.value?.trim();
        if (next != null && next.isNotEmpty) {
          unawaited(_navigateTo(next));
        }
      });
    }
    unawaited(_initWebview());
  }

  Future<void> _initWebview() async {
    if (Platform.isWindows) {
      await _initWindowsWebview();
      return;
    }
    if (Platform.isMacOS && wf.WebViewPlatform.instance != null) {
      await _initAppleWebview();
      return;
    }
    if (mounted) {
      setState(() {
        _errorMessage =
            'WebView nhúng không khả dụng trong môi trường này. '
            'Bạn có thể mở bằng cửa sổ riêng hoặc trình duyệt hệ thống.';
        _isLoading = false;
      });
    }
  }

  Future<void> _initAppleWebview() async {
    try {
      final controller = wf.WebViewController()
        ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          wf.NavigationDelegate(
            onPageStarted: (url) {
              if (!mounted) return;
              setState(() {
                _isLoading = true;
                if (url.isNotEmpty) {
                  _currentUrl = url;
                  _urlController.text = url;
                }
              });
            },
            onPageFinished: (url) async {
              if (!mounted) return;
              final back = await _appleController?.canGoBack() ?? false;
              final forward = await _appleController?.canGoForward() ?? false;
              final title = await _appleController?.getTitle();
              if (!mounted) return;
              setState(() {
                _isLoading = false;
                _canGoBack = back;
                _canGoForward = forward;
                if (url.isNotEmpty) {
                  _currentUrl = url;
                  _urlController.text = url;
                }
                if (title != null && title.trim().isNotEmpty) {
                  _documentTitle = title.trim();
                }
              });
            },
            onWebResourceError: (error) {
              if (!mounted) return;
              if (error.isForMainFrame ?? true) {
                setState(() {
                  _isLoading = false;
                  _errorMessage =
                      'Không tải được trang (${error.description}). '
                      'Kiểm tra kết nối hoặc mở bằng trình duyệt.';
                });
              }
            },
          ),
        );

      _appleController = controller;
      final uri = _parseNavigableUri(_currentUrl);
      if (uri != null) {
        await controller.loadRequest(uri);
      }
      if (mounted) {
        setState(() {
          _isInitialized = true;
        });
      }
    } catch (e) {
      debugPrint('ApiMonitorWorkspace: failed to init macOS webview: $e');
      if (mounted) {
        setState(() {
          _errorMessage =
              'Không khởi tạo được WKWebView nhúng ($e). '
              'Bạn vẫn có thể mở bằng cửa sổ riêng hoặc trình duyệt.';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _initWindowsWebview() async {
    try {
      final controller = WebviewController();
      _windowsController = controller;
      _windowsInitCalled = true;
      await controller.initialize();

      _subscriptions.addAll([
        controller.loadingState.listen((state) {
          if (mounted) {
            setState(() {
              _isLoading = state == LoadingState.loading;
            });
          }
        }),
        controller.historyChanged.listen((event) {
          if (mounted) {
            setState(() {
              _canGoBack = event.canGoBack;
              _canGoForward = event.canGoForward;
            });
          }
        }),
        controller.url.listen((url) {
          if (mounted && url.isNotEmpty) {
            setState(() {
              _currentUrl = url;
              _urlController.text = url;
            });
          }
        }),
        controller.title.listen((title) {
          if (mounted && title.isNotEmpty) {
            setState(() {
              _documentTitle = title;
            });
          }
        }),
      ]);

      await controller.setBackgroundColor(Colors.transparent);
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await controller.loadUrl(_currentUrl);

      if (mounted) {
        setState(() {
          _isInitialized = true;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('ApiMonitorWorkspace: failed to initialize webview: $e');
      if (mounted) {
        setState(() {
          _errorMessage =
              'Không khởi tạo được WebView2.\nHãy kiểm tra đã cài Microsoft Edge WebView2 Runtime chưa.';
          _isLoading = false;
        });
      }
    }
  }

  Uri? _parseNavigableUri(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final withScheme = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    return Uri.tryParse(withScheme);
  }

  Future<void> _navigateTo(String raw) async {
    final uri = _parseNavigableUri(raw);
    if (uri == null) return;
    setState(() {
      _errorMessage = null;
      _isLoading = true;
      _currentUrl = uri.toString();
      _urlController.text = _currentUrl;
    });
    if (Get.isRegistered<ApiMonitorService>()) {
      Get.find<ApiMonitorService>().dashboardUrl.value = _currentUrl;
    }
    if (_appleController != null) {
      await _appleController!.loadRequest(uri);
    } else if (_windowsController != null && _isInitialized) {
      await _windowsController!.loadUrl(_currentUrl);
    } else {
      await _initWebview();
    }
  }

  Future<void> _goBack() async {
    if (_appleController != null) {
      if (await _appleController!.canGoBack()) {
        await _appleController!.goBack();
      }
    } else {
      await _windowsController?.goBack();
    }
  }

  Future<void> _goForward() async {
    if (_appleController != null) {
      if (await _appleController!.canGoForward()) {
        await _appleController!.goForward();
      }
    } else {
      await _windowsController?.goForward();
    }
  }

  Future<void> _reload() async {
    setState(() {
      _errorMessage = null;
      _isLoading = true;
    });
    if (_appleController != null) {
      await _appleController!.reload();
    } else if (_windowsController != null && _isInitialized) {
      await _windowsController!.reload();
    } else {
      await _initWebview();
    }
  }

  @override
  void dispose() {
    _shellUrlWorker?.dispose();
    _urlController.dispose();
    for (final s in _subscriptions) {
      s.cancel();
    }
    if (_windowsInitCalled && _windowsController != null) {
      try {
        unawaited(_windowsController!.dispose());
      } catch (_) {
        // Guard against webview_windows LateInitializationError if closed early.
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final shellBox = Material(
      color: Colors.transparent,
      child: Container(
        key: const Key('api-monitor-dialog'),
        decoration: widget.embedded
            ? BoxDecoration(
                color: AppCyberTheme.panelBackgroundStrong.withValues(
                  alpha: 0.96,
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.cardBorder),
              )
            : BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppCyberTheme.panelBackgroundStrong,
                    AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.96),
                    AppCyberTheme.panelBackgroundStrong,
                  ],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.dialogBorder),
                boxShadow: [
                  BoxShadow(
                    color: palette.dialogGlowColor,
                    blurRadius: 38,
                    spreadRadius: -8,
                  ),
                ],
              ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.embedded ? 12 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              if (_isLoading)
                LinearProgressIndicator(
                  minHeight: 2.5,
                  backgroundColor: Colors.transparent,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    AppCyberTheme.electricBlue,
                  ),
                )
              else
                Divider(
                  height: 1,
                  thickness: 1,
                  color: AppCyberTheme.lineBlue.withValues(alpha: 0.3),
                ),
              Expanded(child: _buildBody(context)),
            ],
          ),
        ),
      ),
    );

    if (widget.embedded) {
      return Padding(padding: const EdgeInsets.all(10), child: shellBox);
    }

    final size = MediaQuery.sizeOf(context);
    final width = size.width < 760 ? size.width * 0.98 : size.width * 0.94;
    final height = size.height < 640 ? size.height * 0.98 : size.height * 0.92;
    return SafeArea(
      child: Center(
        child: SizedBox(width: width, height: height, child: shellBox),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: AppCyberTheme.panelBackground.withValues(alpha: 0.85),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
            ),
            child: Icon(
              Icons.query_stats_outlined,
              size: 18,
              color: palette.accent,
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              _documentTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.uiTextStyle(
                size: 12.6,
                weight: FontWeight.w700,
                color: AppCyberTheme.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          IconButton(
            tooltip: 'Lùi',
            iconSize: 17,
            visualDensity: VisualDensity.compact,
            onPressed: _canGoBack && _isInitialized ? _goBack : null,
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
          ),
          IconButton(
            tooltip: 'Tiến',
            iconSize: 17,
            visualDensity: VisualDensity.compact,
            onPressed: _canGoForward && _isInitialized ? _goForward : null,
            icon: const Icon(Icons.arrow_forward_ios_rounded),
          ),
          IconButton(
            tooltip: 'Tải lại',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SizedBox(
              height: 34,
              child: TextField(
                key: const Key('api-monitor-url-field'),
                controller: _urlController,
                onSubmitted: _navigateTo,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.4,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Nhập URL dashboard…',
                  prefixIcon: const Icon(Icons.link_rounded, size: 15),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Sao chép URL',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            onPressed: _copyUrl,
            icon: const Icon(Icons.copy_outlined),
          ),
          if (Get.isRegistered<ApiMonitorService>())
            IconButton(
              tooltip: 'Mở cửa sổ riêng',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: () {
                final service = Get.find<ApiMonitorService>();
                final url = _urlController.text.trim();
                if (url.isNotEmpty) service.dashboardUrl.value = url;
                unawaited(service.openStandaloneWindow());
              },
              icon: const Icon(Icons.open_in_new_rounded),
            ),
          IconButton(
            tooltip: 'Mở bằng trình duyệt',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            onPressed: _openInBrowser,
            icon: const Icon(Icons.open_in_browser_rounded),
          ),
          const SizedBox(width: 4),
          Container(
            height: 20,
            width: 1,
            color: AppCyberTheme.lineBlue.withValues(alpha: 0.4),
          ),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('close-api-monitor-dialog'),
            tooltip: 'Đóng',
            iconSize: 19,
            visualDensity: VisualDensity.compact,
            onPressed: () {
              if (widget.onClose != null) {
                widget.onClose!();
              } else {
                Navigator.of(context).pop();
              }
            },
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.public_outlined,
                size: 46,
                color: Colors.amberAccent,
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: AppCyberTheme.uiTextStyle(
                    size: 13.5,
                    color: AppCyberTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (Get.isRegistered<ApiMonitorService>())
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(
                        Get.find<ApiMonitorService>().openStandaloneWindow(),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('Mở cửa sổ riêng'),
                    ),
                  FilledButton.icon(
                    onPressed: _openInBrowser,
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('Mở bằng trình duyệt hệ thống'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (!_isInitialized) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 34,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppCyberTheme.electricBlue,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Đang khởi tạo WebView…',
              style: AppCyberTheme.dataTextStyle(
                size: 12,
                color: AppCyberTheme.textMuted,
              ),
            ),
          ],
        ),
      );
    }

    if (_appleController != null) {
      return Container(
        color: Colors.white,
        child: wf.WebViewWidget(controller: _appleController!),
      );
    }
    if (_windowsController != null) {
      return Container(color: Colors.white, child: Webview(_windowsController!));
    }
    return const SizedBox.shrink();
  }

  Future<void> _copyUrl() async {
    final url = _currentUrl.isNotEmpty ? _currentUrl : widget.initialUrl;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã sao chép URL API Monitor'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openInBrowser() async {
    final url = _currentUrl.isNotEmpty ? _currentUrl : widget.initialUrl;
    final uri = _parseNavigableUri(url);
    if (uri != null) {
      try {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('ApiMonitorWorkspace: failed to launch browser: $e');
      }
    }
  }
}
