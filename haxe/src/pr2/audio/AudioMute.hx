package pr2.audio;

import openfl.media.SoundMixer;
import openfl.media.SoundTransform;

/** Shared master mute state for either presentation. */
class AudioMute {
	public static var muted(default, null):Bool = false;
	private static var listeners:Array<Bool->Void> = [];

	public static function setMuted(value:Bool):Void {
		muted = value;
		SoundMixer.soundTransform = new SoundTransform(muted ? 0 : 1);
		for (listener in listeners.copy()) listener(muted);
	}

	public static function addListener(listener:Bool->Void):Void {
		if (listeners.indexOf(listener) < 0) listeners.push(listener);
	}

	public static function removeListener(listener:Bool->Void):Void {
		listeners.remove(listener);
	}
}