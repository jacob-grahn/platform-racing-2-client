package pr2.gameplay.ghost;

/**
	One recorded run: the player's position on every physics frame (30 per
	second), plus a list of the moments something else changed (pose, facing,
	held item, ...). Reads and writes itself as plain text.
**/
class GhostRun {
	private static inline var FORMAT:String = "1";

	public final levelId:Int;
	public final version:Int;
	public final player:String;

	/**
		Shows the player's set (hat, head, body, feet + colors + epic colors + part IDs)
	**/
	public final customize:Array<Int>;

	public final xs:Array<Int> = [];
	public final ys:Array<Int> = [];
	public final changes:Array<{frame:Int, field:String, value:String}> = [];
	public var frames(get, never):Int;

	private final latest:Map<String, String> = new Map();

	public function new(levelId:Int, version:Int, player:String, customize:Array<Int>) {
		this.levelId = levelId;
		this.version = version;
		this.player = player;
		this.customize = customize;
	}

	public function addFrame(x:Float, y:Float):Void {
		xs.push(Math.round(x));
		ys.push(Math.round(y));
	}

	/** Records `field` for the newest frame, but only when its value changed. **/
	public function setField(field:String, value:String):Void {
		if (latest.get(field) == value) return;
		latest.set(field, value);
		changes.push({frame: frames - 1, field: field, value: value});
	}

	public function toText():String {
		// Positions are stored as steps from the previous frame. Identical steps in
		// a row are written once with a count: "5,0*12" = moved 5 right, 12 times.
		var steps:Array<String> = [];
		var previous = "";
		var count = 0;
		for (i in 0...frames) {
			var dx = i == 0 ? xs[0] : xs[i] - xs[i - 1];
			var dy = i == 0 ? ys[0] : ys[i] - ys[i - 1];
			var step = '$dx,$dy';
			if (count > 0 && step == previous) {
				count++;
				continue;
			}
			if (count > 0) steps.push(count == 1 ? previous : '$previous*$count');
			previous = step;
			count = 1;
		}
		if (count > 0) steps.push(count == 1 ? previous : '$previous*$count');

		return [
			"pr2ghost=" + FORMAT,
			"level_id=" + levelId,
			"version=" + version,
			"player=" + ~/[\r\n]/g.replace(player, " "),
			"customize=" + customize.join("`"),
			"frames=" + frames,
			"steps=" + steps.join(";"),
			"changes=" + [for (c in changes) '${c.frame},${c.field},${c.value}'].join(";")
		].join("\n") + "\n";
	}

	/** Returns null when the text is not a complete, readable run. **/
	public static function fromText(text:String):Null<GhostRun> {
		var fields:Map<String, String> = new Map();
		for (line in text.split("\n")) {
			var equals = line.indexOf("=");
			if (equals > 0) fields.set(line.substr(0, equals), StringTools.rtrim(line.substr(equals + 1)));
		}
		if (fields.get("pr2ghost") != FORMAT || !fields.exists("steps") || !fields.exists("customize")) return null;

		var customize = [for (number in fields.get("customize").split("`")) intOf(number)];
		if (customize.length != 12) return null;

		var run = new GhostRun(intOf(fields.get("level_id")), intOf(fields.get("version")), fields.get("player"), customize);
		var x = 0;
		var y = 0;
		for (step in fields.get("steps").split(";")) {
			var parts = step.split("*");
			var xy = parts[0].split(",");
			if (xy.length != 2) return null;
			var repeat = parts.length > 1 ? intOf(parts[1]) : 1;
			for (_ in 0...repeat) {
				x += intOf(xy[0]);
				y += intOf(xy[1]);
				run.addFrame(x, y);
			}
		}
		if (run.frames != intOf(fields.get("frames"))) return null;

		var changeText = fields.get("changes");
		if (changeText != null && changeText != "") {
			for (change in changeText.split(";")) {
				var parts = change.split(",");
				if (parts.length != 3) return null;
				run.changes.push({frame: intOf(parts[0]), field: parts[1], value: parts[2]});
			}
		}
		return run;
	}

	private static function intOf(value:Null<String>):Int {
		var parsed = value == null ? null : Std.parseInt(value);
		return parsed == null ? 0 : parsed;
	}

	private function get_frames():Int {
		return xs.length;
	}
}
