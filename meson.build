project('wallpaper-picker', ['vala', 'c'], version: '0.1.0', meson_version: '>=0.60.0')

add_project_arguments('--pkg=posix', language: 'vala')

glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
gio_dep = dependency('gio-2.0')
gee_dep = dependency('gee-0.8')
json_dep = dependency('json-glib-1.0')
gdk_pixbuf_dep = dependency('gdk-pixbuf-2.0')
gtk_dep = dependency('gtk4')
adw_dep = dependency('libadwaita-1')

core_sources = files(
  'src/config/Config.vala',
  'src/config/ConfigStore.vala',
  'src/backend/CommandTemplate.vala',
  'src/library/WallpaperItem.vala',
  'src/library/LibraryScanner.vala',
  'src/library/ThumbnailCache.vala',
  'src/backend/ProcessState.vala',
  'src/backend/BackendRunner.vala',
)
cc = meson.get_compiler('c')
math_dep = cc.find_library('m', required: false)
core_deps = [glib_dep, gobject_dep, gio_dep, gee_dep, json_dep, gdk_pixbuf_dep, math_dep]

test_sources = files(
  'tests/test-main.vala',
  'tests/test-utils.vala',
  'tests/test-config-store.vala',
  'tests/test-command-template.vala',
  'tests/test-library-scanner.vala',
  'tests/test-thumbnail-cache.vala',
  'tests/test-backend-runner.vala',
)
test_exe = executable('test-wallpaper-picker', test_sources + core_sources, dependencies: core_deps)
test('unit', test_exe, timeout: 120)

app_sources = files(
  'src/main.vala',
  'src/backend/Outputs.vala',
  'src/ui/BackendEditorDialog.vala',
  'src/ui/SettingsDialog.vala',
  'src/ui/WallpaperTile.vala',
  'src/ui/AppWindow.vala',
)
executable('wallpaper-picker', app_sources + core_sources,
  dependencies: core_deps + [gtk_dep, adw_dep],
  install: true)

install_data('data/com.paxseeker.WallpaperPicker.desktop',
  install_dir: join_paths(get_option('datadir'), 'applications'))

install_data('data/icons/hicolor/scalable/apps/com.paxseeker.WallpaperPicker.svg',
  install_dir: join_paths(get_option('datadir'), 'icons', 'hicolor', 'scalable', 'apps'))

install_data('data/icons/hicolor/256x256/apps/com.paxseeker.WallpaperPicker.png',
  install_dir: join_paths(get_option('datadir'), 'icons', 'hicolor', '256x256', 'apps'))
