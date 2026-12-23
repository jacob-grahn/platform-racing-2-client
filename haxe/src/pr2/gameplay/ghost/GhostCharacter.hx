package pr2.gameplay.ghost;

import openfl.events.Event;
import pr2.character.RemoteCharacter;
import pr2.gameplay.MiniMapDot;
import pr2.gameplay.RotationMath;

/**
	A RemoteCharacter that follows a recorded run instead of network messages.
	Wears the Invisible set in one flat color, plus the hats worn in the run.
**/
class GhostCharacter extends RemoteCharacter {
	private static inline var INVISIBLE_HEAD:Int = 14;
	private static inline var INVISIBLE_BODY:Int = 11;
	private static inline var INVISIBLE_FEET:Int = 11;
	// The server only hands out small temp ids, so these never clash with players.
	private static inline var FIRST_TEMP_ID:Int = 900;
	private static inline var HAT_ALPHA:Float = 0.5;

	// From PR2's own color picker, chosen to look as different as possible from
	// each other and from yellow, which is the local player's minimap dot.
	private static final COLORS:Array<Int> = [
		0x0066FF, // blue
		0xFF0033, // red
		0x339900, // green
		0xFF9900, // orange
		0xFF33FF, // pink
		0x33FFCC, // mint
		0x990066, // plum
		0x663300, // brown
		0x33CCFF, // sky blue
		0xFFCCCC, // pale pink
		0x006666 // teal
	];

	public final run:GhostRun;
	public final color:Int;

	private var frame:Int = 0;
	private var nextChange:Int = 0;

	public function new(run:GhostRun, slot:Int, dot:MiniMapDot) {
		super(FIRST_TEMP_ID + slot, dot, run.player, 1, INVISIBLE_HEAD, INVISIBLE_BODY, INVISIBLE_FEET);
		this.run = run;
		color = COLORS[slot % COLORS.length];
		dot.setColor(color);
		// The second color is the epic color. Using both makes see-through parts more vivid.
		setColors(0, -1, color, color, color, color, color, color);
		display.hatSocket.alpha = HAT_ALPHA;
		// GhostRace moves ghosts itself so they stay in step with the player.
		removeEventListener(Event.ENTER_FRAME, onEnterFrame);
	}

	/** Moves the ghost to the given frame of its run. **/
	public function showFrame(frame:Int):Void {
		if (removed || fadeOutStarted) return;
		if (frame >= run.frames) {
			beginRemove();
			return;
		}
		this.frame = frame;
		stepFrame();
	}

	override private function go(_:Event, advanceAnimation:Bool):Void {
		if (mapRotationSource != null) mapRotation = mapRotationSource();

		var update:Dynamic = {};
		while (nextChange < run.changes.length && run.changes[nextChange].frame <= frame) {
			var change = run.changes[nextChange];
			if (change.field == "hats") {
				var hats:Array<Int> = [for (number in change.value.split("_")) Std.parseInt(number)];
				for (slot in 0...4) {
					hats[slot * 3 + 1] = color;
					hats[slot * 3 + 2] = -1;
				}
				setHats(hats);
			} else {
				Reflect.setField(update, change.field, change.value);
			}
			nextChange++;
		}
		applyQueuedUpdate(update);

		posX = run.xs[frame];
		posY = run.ys[frame];
		var place = RotationMath.rotatePoint(posX, posY, -(mapRotation + remoteRotation));
		lastX = x;
		lastY = y;
		x = place.x;
		y = place.y;
		rotation = mapRotation + remoteRotation + rotMod;
		if (mapDot != null) {
			var dotPlace = RotationMath.rotatePoint(posX, posY, -remoteRotation);
			mapDot.x = dotPlace.x;
			mapDot.y = dotPlace.y;
		}
		updateSegs(mapRotation);
		if (advanceAnimation) display.advanceOneFrame();
	}
}
