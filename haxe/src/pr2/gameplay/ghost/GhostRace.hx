package pr2.gameplay.ghost;

import pr2.gameplay.player.LocalPlayerState;
import pr2.lobby.LobbySession;

/**
	Records the local player's run and replays the most recent runs as ghosts.

	Ghosts are kept off the course's player list on purpose: anything on that
	list can be squashed or stung, which sends messages to the game server.

	Runs are stored through tools/dev_proxy.py (GET and POST /ghosts/...). On a
	server without that endpoint, no ghosts appear and nothing else changes.
**/
@:access(pr2.gameplay.Course)
class GhostRace {
	private static inline var MAX_GHOSTS:Int = 11;

	private final course:Course;
	private final url:String;
	private final run:GhostRun;
	private var ghosts:Array<GhostCharacter> = [];
	private var frame:Int = 0;
	private var countdownFrames:Int = 0;
	private var removed:Bool = false;

	public function new(course:Course) {
		this.course = course;
		var levelId = Std.int(course.config.levelId);
		var version = course.data.version;
		url = '/ghosts/$levelId/$version';
		var player = course.localCharacter;
		run = new GhostRun(levelId, version, LobbySession.userName == "" ? "Guest" : LobbySession.userName, [
			player.hat1Color, player.headColor, player.bodyColor, player.feetColor,
			player.hat1Color2, player.headColor2, player.bodyColor2, player.feetColor2,
			player.hat1, player.head, player.body, player.feet
		]);
		load();
	}

	/** Call once for every physics frame the local player is racing. **/
	public function record(state:LocalPlayerState):Void {
		var player = course.localCharacter;
		run.addFrame(state.x, state.y);
		run.setField("state", player.state);
		run.setField("scaleX", Std.string(player.facingScaleX));
		run.setField("rot", Std.string(-state.courseRotation));
		run.setField("rotMod", Std.string(player.characterRotation));
		run.setField("item", Std.string(player.item));
		// Up to four stacked hats, three numbers each: id, color, second color.
		run.setField("hats", [
			player.hat1, player.hat1Color, player.hat1Color2,
			player.hat2, player.hat2Color, player.hat2Color2,
			player.hat3, player.hat3Color, player.hat3Color2,
			player.hat4, player.hat4Color, player.hat4Color2
		].join("_"));
		run.setField("jet", state.jetPackActive ? "1" : "0");
		run.setField("parent", state.touchedBlockType == "water" ? "backBackground" : "frontBackground");
	}

	/** Call once per physics frame from "Go" on, even after the player finishes. **/
	public function step():Void {
		if (course.remoteCharacterCount() > 0) removeGhosts();
		if (frame == 0) countdownFrames = course.framesPlaying;
		for (ghost in ghosts) {
			ghost.showFrame(frame);
			if (frame == ghost.run.frames) {
				// Official race times include the countdown, so ghost times do too.
				course.drawingInfo.addGhostFinish(ghost.run.player, countdownFrames + ghost.run.frames - 1);
			}
		}
		frame++;
	}

	public function renderPresentationFrame():Void {
		for (ghost in ghosts) {
			if (!ghost.removed) ghost.renderPresentationFrame();
		}
	}

	/** The player reached the finish: keep the run. Unfinished runs are dropped. **/
	public function finish():Void {
		#if js
		var http = new haxe.Http(url);
		http.setHeader("Content-Type", "text/plain");
		http.setPostData(run.toText());
		http.onError = function(message:String):Void trace("Could not save ghost run: " + message);
		http.request(true);
		#end
	}

	public function remove():Void {
		removed = true;
		removeGhosts();
	}

	private function load():Void {
		#if js
		var http = new haxe.Http(url);
		http.onData = function(text:String):Void {
			if (!removed) spawn(text);
		};
		http.onError = function(message:String):Void trace("No ghost runs loaded: " + message);
		http.request(false);
		#end
	}

	/** `text` holds the newest runs, one after another. **/
	private function spawn(text:String):Void {
		// Real opponents beat ghosts.
		if (course.remoteCharacterCount() > 0 || course.miniMap == null) return;
		for (part in text.split("pr2ghost=").slice(1)) {
			if (ghosts.length >= MAX_GHOSTS) return;
			var run = GhostRun.fromText("pr2ghost=" + part);
			if (run == null || run.frames == 0) continue;
			var ghost = new GhostCharacter(run, ghosts.length, course.miniMap.getDot());
			ghost.bindMapRotation(function():Float return course.localCharacter == null ? 0 : course.localCharacter.controller.courseRotation);
			ghost.onParentChange = function(layer:String):Void {
				ghost.setPresentationLayer(layer);
				course.moveCharacterToLayer(ghost, layer);
			};
			// Index 0 draws ghosts behind the player.
			course.characterLayer.addChildAt(ghost, 0);
			ghosts.push(ghost);
			ghost.showFrame(frame);
		}
	}

	private function removeGhosts():Void {
		for (ghost in ghosts) ghost.remove();
		ghosts = [];
	}
}
