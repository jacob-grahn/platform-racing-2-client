package pr2.runtime;

#if (js && html5)
import js.Browser;
import js.html.MediaQueryList;
import lime.ui.Window;
import openfl.Lib;
import openfl.display.DisplayObject;
import openfl.display.DisplayObjectContainer;
import openfl.display.Stage;
import openfl.text.TextField;

/**
	Keeps the HTML5 game sharp on high-DPI (Retina) screens.

	Two separate things blur a browser canvas:

	1. Density. Lime 8.3.2 reads `devicePixelRatio` once, when it creates the
	   window, and OpenFL copies it into its renderer once, when it creates the
	   stage. If that first read is wrong (seen on macOS Chrome, where the game
	   started at 1x on a 2x screen), or the ratio changes later (window moved to
	   another display, browser zoom), the game draws at the wrong resolution and
	   the browser stretches it.

	2. Position. The page centred the game with CSS (`min(100vw, 137.5vh)` plus
	   flexbox), which leaves the canvas at fractional offsets such as 123.8125px.
	   A canvas that doesn't start on a whole device pixel has to be resampled by
	   the browser / operating-system compositor, which softens every frame.

	`sync()` fixes both. Nothing here runs per frame: it runs once at startup,
	then only when the window is resized, the pixel ratio changes, the tab
	becomes visible again, or a page switches between the fixed-stage and
	full-viewport layouts (`PageViewport.apply`).
**/
@:access(lime.ui.Window)
@:access(lime._internal.backend.html5.HTML5Window)
@:access(openfl.display.Stage)
@:access(openfl.display.DisplayObject)
@:access(openfl.display.DisplayObjectRenderer)
@:access(openfl.display.Graphics)
@:access(openfl.text.TextField)
class HighDpiSync {
	private static var window:Null<Window>;
	private static var ratioQuery:Null<MediaQueryList>;

	public static function install(target:Window):Void {
		window = target;
		sync();
		Browser.window.addEventListener("resize", onEvent);
		Browser.window.addEventListener("pageshow", onEvent);
		Browser.document.addEventListener("visibilitychange", onEvent);
		watchRatio();
	}

	public static function sync():Void {
		layout();
		if (window != null) {
			removeForcedLayer(window);
			enforceDensity(window);
		}
	}

	private static function onEvent(_):Void sync();

	// A media query matching the current ratio fires "change" when it stops
	// matching, i.e. exactly when devicePixelRatio changes.
	private static function watchRatio():Void {
		if (ratioQuery != null) ratioQuery.removeEventListener("change", onRatioChange);
		ratioQuery = Browser.window.matchMedia("(resolution: " + Browser.window.devicePixelRatio + "dppx)");
		ratioQuery.addEventListener("change", onRatioChange);
	}

	private static function onRatioChange(_):Void {
		sync();
		watchRatio();
	}

	/** Size and place #openfl-content on whole device pixels (fixed-stage pages only). **/
	public static function layout():Void {
		var element = Browser.document.getElementById("openfl-content");
		if (element == null) return;
		var style = element.style;
		if (!Browser.document.body.classList.contains("pr2-fixed-stage")) {
			style.removeProperty("position");
			style.removeProperty("left");
			style.removeProperty("top");
			style.removeProperty("width");
			style.removeProperty("height");
			return;
		}
		var ratio = Browser.window.devicePixelRatio;
		if (!(ratio > 0)) ratio = 1;
		var viewWidth = Browser.window.innerWidth;
		var viewHeight = Browser.window.innerHeight;
		var width = Math.floor(Math.min(viewWidth, viewHeight * pr2.Constants.STAGE_WIDTH / pr2.Constants.STAGE_HEIGHT));
		var height = Math.floor(width * pr2.Constants.STAGE_HEIGHT / pr2.Constants.STAGE_WIDTH);
		// Whole CSS pixels (Lime sizes the canvas from clientWidth) that are also
		// whole device pixels (e.g. multiples of 4 at a 1.25 ratio).
		width = wholeDevicePixels(width, ratio);
		height = wholeDevicePixels(height, ratio);
		// Centre on offsets that are whole CSS pixels (exact in the browser's
		// layout units) and whole device pixels.
		var left = wholeDevicePixels(Math.floor((viewWidth - width) / 2), ratio);
		var top = wholeDevicePixels(Math.floor((viewHeight - height) / 2), ratio);
		style.position = "absolute";
		style.left = left + "px";
		style.top = top + "px";
		style.width = width + "px";
		style.height = height + "px";
	}

	/**
		The largest whole CSS-pixel value <= `cssPixels` that is also a whole
		number of device pixels (e.g. a multiple of 4 at ratio 1.25). Searches at
		most 64 steps; at an unusual zoom ratio with no such value nearby it
		returns `cssPixels` unchanged rather than shrinking the game.
	**/
	private static function wholeDevicePixels(cssPixels:Int, ratio:Float):Int {
		var value = cssPixels;
		for (_ in 0...64) {
			if (value < 0) break;
			if (isWhole(value * ratio)) return value; // 0 always qualifies
			value--;
		}
		return cssPixels;
	}

	private static inline function isWhole(value:Float):Bool return Math.abs(value - Math.round(value)) < 0.0001;

	// Lime adds `transform: translateZ(0)` to its canvas. A WebGL canvas is
	// composited on its own already; the forced 3D transform only adds another
	// place for the compositor to resample it.
	private static function removeForcedLayer(window:Window):Void {
		var canvas = window.__backend.canvas;
		if (canvas == null) return;
		canvas.style.removeProperty("transform");
		canvas.style.removeProperty("-webkit-transform");
	}

	/**
		Pixels drawn per CSS pixel: the screen's ratio, but never below 2. On a
		1x monitor the game is drawn at 2x and the browser shrinks it to fit,
		which smooths text and edges the way Flash's own anti-aliasing did.
	**/
	public static inline var MIN_RENDER_SCALE:Float = 2;

	private static function renderScale():Float {
		var ratio = Browser.window.devicePixelRatio;
		if (!(ratio > 0)) ratio = 1;
		return Math.max(ratio, MIN_RENDER_SCALE);
	}

	/** Bring Lime's canvas and OpenFL's renderer to the render scale. **/
	private static function enforceDensity(window:Window):Void {
		var backend = window.__backend;
		if (backend == null || backend.canvas == null) return;
		var ratio = renderScale();
		if (backend.scale == ratio) return;

		// Lime: re-allocate the canvas backing store through its own resize path.
		backend.scale = ratio;
		window.__scale = ratio;
		window.__width = 0;
		window.__height = 0;
		backend.cacheElementWidth = -1;
		backend.cacheElementHeight = -1;
		backend.updateSize();

		// OpenFL: its renderer's pixel ratio is only set when the stage is created.
		var stage:Stage = Lib.current == null ? null : Lib.current.stage;
		if (stage == null) return;
		if (stage.__renderer != null) stage.__renderer.__pixelRatio = ratio;
		stage.__resize();
		invalidate(stage);
	}

	// Shapes and text are cached as textures at the old ratio; mark them for redraw.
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