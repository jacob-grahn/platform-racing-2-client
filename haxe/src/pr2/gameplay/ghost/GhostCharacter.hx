package pr2.gameplay.ghost;

import openfl.events.Event;
import pr2.character.RemoteCharacter;
import pr2.gameplay.MiniMapDot;
import pr2.gameplay.RotationMath;

/**
	A RemoteCharacter that follows a recorded run instead of network messages.
	Wears the Invisible set in one flat color, with no hat.
**/
class GhostCharacter extends RemoteCharacter {
	private static inline var INVISIBLE_HEAD:Int = 14;
	private static inline var INVISIBLE_BODY:Int = 11;
	private static inline var INVISIBLE_FEET:Int = 11;
	// The server only hands out small temp ids, so these never clash with players.
	private static inline var FIRST_TEMP_ID:Int = 900;

	public final run:GhostRun;
	public final color:Int;

	private var frame:Int = 0;
	private var nextChange:Int = 0;

	public function new(run:GhostRun, slot:Int, dot:MiniMapDot) {
		dot.setTempID(slot);
		super(FIRST_TEMP_ID + slot, dot, run.player, 1, INVISIBLE_HEAD, INVISIBLE_BODY, INVISIBLE_FEET);
		this.run = run;
		color = MiniMapDot.colorForTempId(slot);
		setColors(0, -1, color, -1, color, -1, color, -1);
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
			Reflect.setField(update, run.changes[nextChange].field, run.changes[nextChange].value);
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
