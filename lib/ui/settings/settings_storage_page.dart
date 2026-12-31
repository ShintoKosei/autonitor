part of 'settings_page.dart';

Widget _buildStorageSection(
  BuildContext context,
  WidgetRef ref,
  AppSettings settings,
  AppLocalizations l10n,
  TextEditingController historyController,
  void Function(WidgetRef, int) onLimitUpdate,
) {
  final theme = Theme.of(context);
  final colorScheme = theme.colorScheme;

  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _buildSectionHeader(context, l10n.storage_settings),
      SwitchListTile(
        secondary: Icon(
          Icons.person_outline_outlined,
          color: colorScheme.onSurfaceVariant,
        ),
        title: Text(l10n.save_avatar_history),
        value: settings.saveAvatarHistory,
        onChanged: (v) =>
            ref.read(settingsProvider.notifier).updateSaveAvatarHistory(v),
      ),
      if (settings.saveAvatarHistory)
        _SettingsDropdownTile<AvatarQuality>(
          title: l10n.avatar_quality,
          icon: Icons.high_quality,
          currentValue: settings.avatarQuality,
          options: {
            AvatarQuality.high: l10n.quality_high,
            AvatarQuality.low: l10n.quality_low,
          },
          onChanged: (v) {
            if (v != null) {
              ref.read(settingsProvider.notifier).updateAvatarQuality(v);
            }
          },
        ),
      SwitchListTile(
        secondary: Icon(
          Icons.image_outlined,
          color: colorScheme.onSurfaceVariant,
        ),
        title: Text(l10n.save_banner_history),
        value: settings.saveBannerHistory,
        onChanged: (bool newValue) {
          ref.read(settingsProvider.notifier).updateSaveBannerHistory(newValue);
        },
      ),
      _SettingsDropdownTile<MediaSaveScope>(
        title: l10n.media_save_scope,
        icon: Icons.group_outlined,
        currentValue: settings.mediaSaveScope,
        options: {
          MediaSaveScope.all: l10n.media_save_all,
          MediaSaveScope.followingOnly: l10n.media_save_following_only,
          MediaSaveScope.mutualOnly: l10n.media_save_mutual_only,
          MediaSaveScope.trustedCircle: l10n.media_save_trusted_circle,
        },
        onChanged: (value) {
          if (value != null) {
            ref.read(settingsProvider.notifier).updateMediaSaveScope(value);
          }
        },
      ),
      if (settings.mediaSaveScope == MediaSaveScope.trustedCircle)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.trusted_circle_handles_hint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final handle in settings.trustedCircleHandles)
                    InputChip(
                      label: Text('@$handle'),
                      onDeleted: () {
                        final next = List<String>.from(
                          settings.trustedCircleHandles,
                        )..remove(handle);
                        ref
                            .read(settingsProvider.notifier)
                            .updateTrustedCircleHandles(next);
                      },
                    ),
                  if (settings.trustedCircleHandles.length < 10)
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 16),
                      label: Text(l10n.trusted_circle_add_handle),
                      onPressed: () async {
                        final ctrl = TextEditingController();
                        final added = await showDialog<String>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(l10n.trusted_circle_handles),
                            content: TextField(
                              controller: ctrl,
                              autofocus: true,
                              decoration: InputDecoration(
                                prefixText: '@',
                                hintText: 'username',
                                helperText: l10n.trusted_circle_limit_hint,
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: Text(l10n.cancel),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(ctx, ctrl.text),
                                child: Text(l10n.save),
                              ),
                            ],
                          ),
                        );
                        if (added != null && added.trim().isNotEmpty) {
                          ref
                              .read(settingsProvider.notifier)
                              .updateTrustedCircleHandles([
                                ...settings.trustedCircleHandles,
                                added,
                              ]);
                        }
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
    ],
  );
}
