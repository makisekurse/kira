import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../routing/app_router.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_status_colors.dart';
import '../../utils/app_logger.dart';
import '../../utils/screen_layout.dart';
import '../../utils/toast.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/setting_tile_group.dart';
import '../../widgets/settings_section.dart';
import 'pica_ui_helpers.dart';

/// 哔咔独立账号、双线路/反代测速、4 档图片画质与入口安全设置页。
class PicaAccountPage extends StatefulWidget {
  const PicaAccountPage({super.key});

  @override
  State<PicaAccountPage> createState() => _PicaAccountPageState();
}

class _PicaAccountPageState extends State<PicaAccountPage> {
  final _pica = PicaSettings();
  final _api = PicaApi();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _customHostController = TextEditingController();

  bool _obscurePassword = true;
  bool _submitting = false;
  bool _punching = false;
  bool _probing = false;
  final Map<PicaApiRoute, int?> _probeResults = {};
  final Set<PicaApiRoute> _probedRoutes = {};

  @override
  void initState() {
    super.initState();
    _emailController.text = _pica.email;
    _passwordController.text = _pica.password;
    _customHostController.text = _pica.customApiHost;
    _pica.addListener(_onChanged);
  }

  @override
  void dispose() {
    _pica.removeListener(_onChanged);
    _emailController.dispose();
    _passwordController.dispose();
    _customHostController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _submitLogin() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty || _submitting) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      await _api.login(email: email, password: password);
      if (!mounted) return;
      showToast(context, AppLocalizations.of(context)!.picaLoginSuccess);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_account.login',
        ),
      );
      if (mounted) showToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _punchIn() async {
    if (_punching || !_pica.isLoggedIn) return;
    setState(() => _punching = true);
    try {
      await _api.punchIn();
      if (!mounted) return;
      showToast(context, AppLocalizations.of(context)!.picaPunchInSuccess);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_account.punch_in',
        ),
      );
      if (mounted) showToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _punching = false);
    }
  }

  Future<void> _logout() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.picaLogoutButton,
      content: l10n.picaLogoutConfirm,
      confirmLabel: l10n.confirmButton,
      destructive: true,
    );
    if (!confirmed) return;
    await _pica.clearSession();
    _api.clearCaches();
    _emailController.clear();
    _passwordController.clear();
  }

  Future<void> _saveCustomHost() async {
    final raw = _customHostController.text.trim();
    await _pica.setCustomApiHost(raw);
    _customHostController.text = _pica.customApiHost;
    if (_pica.customApiHost.isNotEmpty) {
      await _pica.setApiRoute(PicaApiRoute.custom);
    }
    _api.clearCaches();
    if (mounted) {
      showToast(
        context,
        AppLocalizations.of(context)!.commentSettingsSaveButton,
      );
    }
  }

  Future<void> _probeAllRoutes() async {
    if (_probing) return;
    setState(() {
      _probing = true;
      _probeResults.clear();
      _probedRoutes.clear();
    });
    final routesToProbe = <PicaApiRoute>[
      PicaApiRoute.go2778,
      PicaApiRoute.picacomic,
      if (PicaSettings.normalizeCustomBaseUrl(_customHostController.text)
          .isNotEmpty)
        PicaApiRoute.custom,
    ];
    await Future.wait([
      for (final route in routesToProbe)
        _api
            .probeRouteLatency(
              route,
              customHost: route == PicaApiRoute.custom
                  ? _customHostController.text
                  : null,
            )
            .then((ms) {
              if (!mounted) return;
              setState(() {
                _probedRoutes.add(route);
                _probeResults[route] = ms;
              });
            }),
    ]);
    if (mounted) setState(() => _probing = false);
  }

  Widget _buildLatencyBadge(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    PicaApiRoute route,
  ) {
    if (!_probedRoutes.contains(route)) {
      if (_probing) {
        return const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      }
      return const SizedBox.shrink();
    }
    final ms = _probeResults[route];
    final color = ms == null
        ? cs.error
        : ms <= 800
        ? AppStatusColors.success(cs)
        : ms <= 2000
        ? AppStatusColors.warning(cs)
        : cs.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: AppRadius.fullR,
      ),
      child: Text(
        ms == null ? l10n.picaRouteProbeFailed : '${ms}ms',
        style: tt.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildAccountSection(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
  ) {
    if (_pica.isLoggedIn) {
      final profile = _pica.profile;
      final name = (profile?.name.isNotEmpty == true)
          ? profile!.name
          : (_pica.email.isNotEmpty ? _pica.email : l10n.homeSourcePica);
      final punched = profile?.isPunched == true;
      return SettingsSection(
        icon: Icons.verified_user_outlined,
        title: l10n.picaAccountTitle,
        trailing: TextButton.icon(
          onPressed: _logout,
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: Text(l10n.picaLogoutButton),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AccountAvatar(avatar: profile?.avatarUrl, radius: 24),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: tt.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (profile != null && profile.level > 0)
                        Text(
                          'Lv.${profile.level} · ${profile.title.isNotEmpty ? profile.title : 'EXP ${profile.exp}'}',
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      if (profile != null && profile.slogan.isNotEmpty)
                        Text(
                          profile.slogan,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton.tonalIcon(
                  onPressed: (punched || _punching) ? null : _punchIn,
                  icon: _punching
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          punched
                              ? Icons.check_circle_outline_rounded
                              : Icons.event_available_rounded,
                          size: 18,
                        ),
                  label: Text(
                    punched ? l10n.picaPunchedToday : l10n.picaPunchIn,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.picaAutoPunchInTitle),
              subtitle: Text(l10n.picaAutoPunchInDesc),
              value: _pica.autoPunchIn,
              onChanged: (v) => unawaited(_pica.setAutoPunchIn(v)),
            ),
          ],
        ),
      );
    }

    return SettingsSection(
      icon: Icons.login_rounded,
      title: l10n.picaLoginTitle,
      description: l10n.picaLoginPromptDesc,
      child: Column(
        children: [
          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: l10n.picaEmailLabel,
              prefixIcon: const Icon(Icons.person_outline_rounded),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_submitLogin()),
            decoration: InputDecoration(
              labelText: l10n.picaPasswordLabel,
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _submitting ? null : _submitLogin,
              icon: _submitting
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login_rounded),
              label: Text(l10n.picaLoginButton),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteSection(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
  ) {
    Widget routeTile({
      required PicaApiRoute route,
      required String title,
      required String subtitle,
    }) {
      final selected = _pica.apiRoute == route;
      return ListTile(
        selected: selected,
        selectedTileColor: cs.primaryContainer.withValues(alpha: 0.35),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdR),
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_off,
          color: selected ? cs.primary : cs.onSurfaceVariant,
        ),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: _buildLatencyBadge(l10n, cs, tt, route),
        onTap: () {
          unawaited(_pica.setApiRoute(route));
          _api.clearCaches();
        },
      );
    }

    return SettingsSection(
      icon: Icons.dns_rounded,
      title: l10n.picaRouteSectionTitle,
      trailing: FilledButton.tonalIcon(
        onPressed: _probing ? null : _probeAllRoutes,
        icon: _probing
            ? const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.bolt_rounded, size: 16),
        label: Text(l10n.picaRouteProbeAction),
      ),
      child: Column(
        children: [
          routeTile(
            route: PicaApiRoute.go2778,
            title: l10n.picaRouteGo2778,
            subtitle: l10n.picaRouteGo2778Desc,
          ),
          const SizedBox(height: AppSpacing.xs),
          routeTile(
            route: PicaApiRoute.picacomic,
            title: l10n.picaRouteOfficial,
            subtitle: l10n.picaRouteOfficialDesc,
          ),
          const SizedBox(height: AppSpacing.xs),
          routeTile(
            route: PicaApiRoute.custom,
            title: l10n.picaRouteCustom,
            subtitle: _pica.customApiHost.isEmpty
                ? l10n.picaRouteCustomHint
                : _pica.customApiHost,
          ),
          if (_pica.apiRoute == PicaApiRoute.custom ||
              _pica.customApiHost.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _customHostController,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: l10n.picaRouteCustomHint,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton.tonal(
                  onPressed: _saveCustomHost,
                  child: Text(l10n.commentSettingsSaveButton),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQualitySection(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
  ) {
    return SettingsSection(
      icon: Icons.hd_outlined,
      title: l10n.picaQualitySectionTitle,
      description: l10n.picaQualitySrTip,
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<PicaImageQuality>(
          showSelectedIcon: false,
          segments: [
            for (final q in PicaImageQuality.values)
              ButtonSegment<PicaImageQuality>(
                value: q,
                label: Text(picaQualityLabel(l10n, q)),
              ),
          ],
          selected: {_pica.imageQuality},
          onSelectionChanged: (values) {
            unawaited(_pica.setImageQuality(values.first));
          },
        ),
      ),
    );
  }

  Widget _buildSafetyAndFilterSection(AppLocalizations l10n) {
    return SettingTileGroup(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.visibility_off_outlined),
          title: Text(l10n.picaHideEntryTitle),
          subtitle: Text(l10n.picaHideEntryDesc),
          value: _pica.hideEntry,
          onChanged: (v) => unawaited(_pica.setHideEntry(v)),
        ),
        ListTile(
          leading: const Icon(Icons.filter_alt_outlined),
          title: Text(l10n.comicFilterTitle),
          subtitle: Text(
            '${l10n.picaFilterBlockedCategoriesTitle} (${_pica.blockedCategories.length}) · ${l10n.picaFilterBlockedTagsTitle} (${_pica.blockedTags.length})',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.comicFilter),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.picaAccountTitle)),
      body: ListView(
        padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, AppSpacing.xxl),
        children: [
          _buildAccountSection(l10n, cs, tt),
          const SizedBox(height: AppSpacing.md),
          _buildRouteSection(l10n, cs, tt),
          const SizedBox(height: AppSpacing.md),
          _buildQualitySection(l10n, cs, tt),
          const SizedBox(height: AppSpacing.md),
          _buildSafetyAndFilterSection(l10n),
        ],
      ),
    );
  }
}
