package pr2.gameplay.ghost;

import openfl.events.Event;
import pr2.character.RemoteCharacter;
import pr2.gameplay.MiniMapDot;
import pr2.gameplay.RotationMath;

/**
	A RemoteCharacter that follows a recorded run instead of network messages.
	Wears what the player wore, half see-through.
**/
class GhostCharacter extends RemoteCharacter {
	// The server only hands out small temp ids, so these never clash with players.
	private static inline var FIRST_TEMP_ID:Int = 900;
	private static inline var GRAY_DOT:Int = 3;
	private static inline var GHOST_ALPHA:Float = 0.5;

	public final run:GhostRun;

	private var frame:Int = 0;
	private var nextChange:Int = 0;

	public function new(run:GhostRun, slot:Int, dot:MiniMapDot) {
		var set = run.customize;
		super(FIRST_TEMP_ID + slot, dot, run.player, set[8], set[9], set[10], set[11]);
		this.run = run;
		setColors(set[0], set[4], set[1], set[5], set[2], set[6], set[3], set[7]);
		dot.setTempID(GRAY_DOT);
		alpha = GHOST_ALPHA;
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
				setHats([for (number in change.value.split("_")) Std.parseInt(number)]);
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
