project('wallpaper-picker', ['vala', 'c'], version: '0.1.0', meson_version: '>=0.60.0')

add_project_arguments('--pkg=posix', language: 'vala')

glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
gio_dep = dependency('gio-2.0')
gee_dep = dependency('gee-0.8')
json_dep = dependency('json-glib-1.0')
gdk_pixbuf_dep = dependency('gdk-pixbuf-2.0')

core_sources = files(
  'src/config/Config.vala',
  'src/config/ConfigStore.vala',
  'src/backend/CommandTemplate.vala',
  'src/library/WallpaperItem.vala',
  'src/library/LibraryScanner.vala',
)
core_deps = [glib_dep, gobject_dep, gio_dep, gee_dep, json_dep, gdk_pixbuf_dep]

test_sources = files(
  'tests/test-main.vala',
  'tests/test-utils.vala',
  'tests/test-config-store.vala',
  'tests/test-command-template.vala',
  'tests/test-library-scanner.vala',
)
test_exe = executable('test-wallpaper-picker', test_sources + core_sources, dependencies: core_deps)
test('unit', test_exe, timeout: 120)
