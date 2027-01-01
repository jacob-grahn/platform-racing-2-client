package pr2.runtime;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.ExprTools;
#end

/**
	OpenFL draws text for the screen's pixel ratio, but ignores how much the
	window enlarges the game, so text gets stretched and looks blurry.
	This makes OpenFL draw text at the size it will appear on screen.
**/
#if !macro
@:access(openfl.display.DisplayObjectRenderer)
@:access(openfl.display.Graphics)
@:access(openfl.display.Stage)
@:access(openfl.text.TextField)
#end
class SharpText {
	#if macro
	/** Swaps the line in OpenFL's Context3DTextField that picks the text's pixel ratio. **/
	public static function patch():Array<Field> {
		var fields = Context.getBuildFields();
		var found = 0;
		function visit(e:Expr):Expr {
			return switch (e.expr) {
				case EBinop(OpAssign, target, _) if (ExprTools.toString(target) == "renderer.__softwareRenderer.__pixelRatio"):
					found++;
					macro $target = pr2.runtime.SharpText.pixelsPerUnit(textField, renderer);
				default: ExprTools.map(e, visit);
			}
		}
		for (field in fields) {
			switch (field.kind) {
				case FFun(f) if (f.expr != null): f.expr = visit(f.expr);
				default:
			}
		}
		if (found != 1) Context.error("SharpText: OpenFL's text code has changed", Context.currentPos());
		return fields;
	}
	#else
	/** How many screen pixels to draw for each game pixel of this text. **/
	public static function pixelsPerUnit(field:openfl.text.TextField, renderer:openfl.display.OpenGLRenderer):Float {
		var normal = renderer.__pixelRatio;
		var stage = renderer.__stage;
		// Only text going straight to the screen. Text drawn into a bitmap keeps OpenFL's size.
		if (stage == null || stage.__renderer != renderer) return normal;

		var full = stage.__displayMatrix.a;
		if (!(full > 0)) return normal;

		// Very large text could exceed the graphics card's texture limit.
		var limit = openfl.display.Graphics.maxTextureWidth;
		var transform = field.__renderTransform;
		var scaleX = Math.sqrt(transform.a * transform.a + transform.b * transform.b);
		var scaleY = Math.sqrt(transform.c * transform.c + transform.d * transform.d);
		if (limit != null && Math.max(field.width * scaleX, field.height * scaleY) * full > limit) return normal;
		return full;
	}
	#end
}