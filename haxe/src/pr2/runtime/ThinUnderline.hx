package pr2.runtime;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.ExprTools;
#end

/**
	The underlines are coming in thicker from OpenFL than they are in Flash.
	This forces OpenFL to use draw instead of text drawing code.
**/
class ThinUnderline {
	#if macro
	public static function patch():Array<Field> {
		var fields = Context.getBuildFields();
		var found = 0;
		function visit(e:Expr):Expr {
			return switch (e.expr) {
				case EIf(condition, _, null) if (ExprTools.toString(condition) == "group.format.underline"):
					found++;
					macro if (group.format.underline)
						pr2.runtime.ThinUnderline.draw(context, color, group.offsetX + scrollX - bounds.x,
							group.offsetY + scrollY + group.ascent + group.descent / 2 - bounds.y, group.width);
				default: ExprTools.map(e, visit);
			}
		}
		for (field in fields) {
			switch (field.kind) {
				case FFun(f) if (f.expr != null): f.expr = visit(f.expr);
				default:
			}
		}
		if (found != 1) Context.error("ThinUnderline: OpenFL's underline code has changed", Context.currentPos());
		return fields;
	}
	#elseif (js && html5)
	public static function draw(context:js.html.CanvasRenderingContext2D, color:String, x:Float, y:Float, width:Float):Void {
		// The context is scaled up to the window; undo that so 1 means one screen pixel.
		var scale:Dynamic = untyped context.getTransform();
		context.save();
		context.setTransform(1, 0, 0, 1, 0, 0);
		context.fillStyle = color;
		context.fillRect(Math.round(x * scale.a + scale.e), Math.floor(y * scale.d + scale.f), Math.round(width * scale.a), 1);
		context.restore();
	}
	#end
}
