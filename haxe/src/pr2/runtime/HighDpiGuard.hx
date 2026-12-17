package pr2.runtime;

#if (js && html5)
import js.Browser;
import lime.ui.Window;
import openfl.Lib;
import openfl.display.DisplayObject;
import openfl.display.DisplayObjectContainer;
import openfl.display.Stage;
import openfl.text.TextField;

/**
	Keeps the HTML5 canvas at the screen's real pixel density.

	Lime 8.3.2 reads `devicePixelRatio` once, when the window is created, and
	OpenFL copies it into its renderer once, when the stage is created. If the
	window starts at the wrong density (seen on macOS Chrome: it can start at
	1x on a 2x screen), neither ever corrects it and everything is drawn at half
	resolution and stretched.

	Every frame this compares the window's scale with `devicePixelRatio` (a
	cheap number check). On a mismatch it re-sizes the canvas through Lime's own
	resize path, updates OpenFL's renderer pixel ratio, and marks every display
	object dirty so shapes and text are re-drawn at the new density.
**/
@:access(lime.ui.Window)
@:access(lime._internal.backend.html5.HTML5Window)
@:access(openfl.display.Stage)
@:access(openfl.display.DisplayObject)
@:access(openfl.display.DisplayObjectRenderer)
@:access(openfl.display.Graphics)
@:access(openfl.text.TextField)
class HighDpiGuard {
	public static function install(window:Window):Void {
		if (window == null) return;
		enforce(window);
		window.onRender.add(function(_):Void enforce(window));
	}

	public static function enforce(window:Window):Void {
		var backend = window.__backend;
		if (backend == null || backend.canvas == null) return;
		var ratio = Browser.window.devicePixelRatio;
		if (!(ratio > 0) || backend.scale == ratio) return;

		// 1. Lime: re-allocate the canvas backing store at the new density.
		backend.scale = ratio;
		window.__scale = ratio;
		window.__width = 0;
		window.__height = 0;
		backend.cacheElementWidth = -1;
		backend.cacheElementHeight = -1;
		backend.updateSize();

		// 2. OpenFL: the renderer's pixel ratio is only set when the stage is
		// created, so update it and re-run the stage resize.
		var stage:Stage = Lib.current == null ? null : Lib.current.stage;
		if (stage == null) return;
		if (stage.__renderer != null) stage.__renderer.__pixelRatio = ratio;
		stage.__resize();

		// 3. Cached vector/text textures were rasterized at the old density.
		invalidate(stage);
	}

	private static function invalidate(object:DisplayObject):Void {
		object.__setTransformDirty();
		object.__setRenderDirty();
		var graphics = object.__graphics;
		if (graphics != null) {
			graphics.__dirty = true;
			graphics.__softwareDirty = true;
			graphics.__hardwareDirty = true;
		}
		var field = Std.downcast(object, TextField);
		if (field != null) {
			field.__dirty = true;
			field.__layoutDirty = true;
		}
		var container = Std.downcast(object, DisplayObjectContainer);
		if (container == null) return;
		for (i in 0...container.numChildren) invalidate(container.getChildAt(i));
	}
}
#end