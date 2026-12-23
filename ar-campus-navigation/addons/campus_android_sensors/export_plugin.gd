@tool
extends EditorPlugin

var _exporter: _CampusSensorsExportPlugin


func _enter_tree() -> void:
	_exporter = _CampusSensorsExportPlugin.new()
	add_export_plugin(_exporter)


func _exit_tree() -> void:
	if _exporter != null:
		remove_export_plugin(_exporter)
		_exporter = null


class _CampusSensorsExportPlugin extends EditorExportPlugin:
	const AAR_PATH := "res://addons/campus_android_sensors/CampusAndroidSensors-release.aar"

	func _get_name() -> String:
		return "CampusAndroidSensors"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray([AAR_PATH])
