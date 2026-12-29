package pr2.lobby.level;

import openfl.display.Sprite;
import openfl.events.MouseEvent;
import openfl.events.TimerEvent;
import openfl.geom.Rectangle;
import openfl.text.TextField;
import openfl.text.TextFormat;
import openfl.utils.Timer;
import pr2.assets.NativeAssetIds.FontAsset;
import pr2.assets.NativeAssets;
import pr2.lobby.Memory;
import pr2.lobby.SecureData;
import pr2.net.CampaignLevelInfo;
import pr2.net.CommandHandler;
import pr2.net.LobbySocket;
import pr2.page.Page;
import pr2.ui.controls.GameScrollBar;
import pr2.ui.view.LoadingView;
import pr2.util.AsyncRemovalGuard;
import pr2.util.AsyncRemovalGuard.AsyncRemovable;

/**
	Shared base for the lobby right-pane level lists (Campaign, All Time Best,
	Search, ...). Shows every level in one scrolling three-column list.

	The server still hands out levels in pages. This class asks for page 1, then
	for each page after it: right away when `loadEverything` is set, otherwise when
	the player gets close to the end of what has loaded. Until the last page arrives
	the scroll bar is sized for a full list, so it doesn't shrink as pages come in.

	Subclasses implement `requestCourses` (a GET for the standard lists, a POST for
	search), which loads the page `getPageNum()`, then call `renderCourses` with
	the result, `endOfList` for an unusable result, or `loadFailed` on an error.
**/
class LevelListingPage extends Page {
	private static inline var LIST_WIDTH:Float = 326;
	private static inline var LIST_BOTTOM:Float = 336;
	private static inline var HEADER_HEIGHT:Float = 26;
	/** Empty space above every section header except the first. */
	private static inline var SECTION_GAP:Float = 24;
	/** Start loading the next page when this close to the end of the list. */
	private static inline var LOAD_AHEAD:Float = 224;
	private static inline var WHEEL_STEP:Float = 40;
	/** How long to wait before asking again when the server says to slow down. */
	private static inline var RETRY_MS:Int = 2000;
	/** Width of the whole game in its own pixels. */
	private static inline var GAME_WIDTH:Float = 550;

	private var mode:String;
	private var pageNum:Int = 1;
	private var pageCount:Int;
	private var pageSize:Int;
	private var listTop:Float;
	private var loadEverything:Bool = false;

	private var list:Sprite;
	private var holder:Sprite;
	private var scrollBar:Null<GameScrollBar>;
	private var loading:Null<LoadingView>;
	private var statusField:Null<TextField>;
	private var retryTimer:Null<Timer>;
	private var levelItems:Array<LevelItem> = [];
	private var loadedIds:Map<Int, Bool> = new Map();
	private var asyncGuard:AsyncRemovalGuard = new AsyncRemovalGuard();
	private var showCoursesTimer:Null<Timer>;
	private var pendingShowCoursesLevels:Null<Array<CampaignLevelInfo>>;

	private var contentHeight:Float = 0;
	private var scrollY:Float = 0;
	private var pagesLoaded:Int = 0;
	private var pageLoading:Bool = false;
	private var hasMore:Bool = true;
	private var roomIsStale:Bool = false;

	public function new(mode:String, pageCount:Int, pageSize:Int, listTop:Float = 0) {
		super();
		this.mode = mode;
		this.pageCount = pageCount;
		this.pageSize = pageSize;
		this.listTop = listTop;
	}

	override public function initialize():Void {
		LevelListingState.currentPageNum = pageNum;
		var remembered:Null<Float> = Memory.get("courseScroll" + mode);
		scrollY = remembered == null ? 0 : remembered;

		// `list` is a fixed window; `holder` is the tall strip that moves behind it.
		list = new Sprite();
		list.y = listTop;
		list.graphics.beginFill(0, 0.01); // nearly invisible, so the wheel works between levels
		list.graphics.drawRect(0, 0, LIST_WIDTH, viewHeight());
		list.graphics.endFill();
		list.scrollRect = new Rectangle(0, 0, LIST_WIDTH, viewHeight());
		list.addEventListener(MouseEvent.MOUSE_WHEEL, onWheel);
		addChild(list);

		holder = new Sprite();
		list.addChild(holder);

		statusField = makeText(12, false);
		statusField.x = 8;
		statusField.width = LIST_WIDTH - 16;
		statusField.visible = false;
		holder.addChild(statusField);

		scrollBar = new GameScrollBar(0, 0, viewHeight(), WHEEL_STEP);
		scrollBar.x = LIST_WIDTH;
		scrollBar.y = listTop;
		scrollBar.setSize(15, viewHeight());
		scrollBar.visible = false;
		scrollBar.jumpToClick = true;
		scrollBar.onScroll = onScrollBar;
		addChild(scrollBar);

		loading = new LoadingView();
		loading.x = 164;
		loading.y = 150;
		addChild(loading);

		LobbySocket.write("set_right_room`none");
		CommandHandler.commandHandler.defineCommand("testLevelAccess", onTestLevelAccess);

		onInitialized();
		startRequest();
	}

	/** Hook for subclasses to add their own controls (e.g. the search box). */
	private function onInitialized():Void {}

	/** Subclasses load page `getPageNum()` here (GET or POST). */
	private function requestCourses():Void {}

	/** Text to show above a page's levels, or null for none. */
	private function sectionTitle(page:Int):Null<String> {
		return null;
	}

	private function watchAsync<T:AsyncRemovable>(resource:T):T {
		return asyncGuard.watch(resource);
	}

	private function guardCallback<T>(callback:T->Void):T->Void {
		return asyncGuard.wrap(callback);
	}

	private function showLoading():Void {
		// Later pages load below the visible area, so only the first shows the spinner.
		if (loading != null) {
			loading.visible = contentHeight == 0;
		}
	}

	private function hideLoading():Void {
		if (loading != null) {
			loading.visible = false;
		}
	}

	// ---- loading pages ---------------------------------------------------

	private function startRequest():Void {
		cancelRetry();
		pageLoading = true;
		pageNum = pagesLoaded + 1;
		requestCourses();
	}

	private function loadMoreIfNeeded():Void {
		if (pageLoading || retryTimer != null || !hasMore || pagesLoaded == 0) {
			return;
		}
		if (loadEverything || scrollY + viewHeight() + LOAD_AHEAD >= contentHeight) {
			startRequest();
		}
	}

	/** Add one page of levels to the bottom of the list. */
	private function renderCourses(levels:Array<CampaignLevelInfo>):Void {
		if (SecureData.getNumber("userRank") < 0) {
			scheduleShowCourses(levels);
			return;
		}
		pageLoading = false;
		pagesLoaded = pageNum;
		hasMore = levels.length >= pageSize && pageNum < pageCount;

		// A level can turn up on two pages if the list changed between requests.
		var fresh = levels.filter(function(info) return !loadedIds.exists(info.levelId));
		var title = sectionTitle(pageNum);
		if (title != null && fresh.length > 0) {
			addHeader(title);
		}
		for (pos in LevelGridLayout.positions(fresh.length, contentHeight)) {
			var info = fresh[pos.index];
			var item = new LevelItem(info, pageNum);
			item.x = pos.x;
			item.y = pos.y;
			loadedIds.set(info.levelId, true);
			levelItems.push(item);
			holder.addChild(item);
		}
		contentHeight += Math.ceil(fresh.length / LevelGridLayout.COLUMNS) * LevelGridLayout.ROW_HEIGHT;

		hideLoading();
		roomIsStale = true;
		// The first page is what the player is looking at; do the rest in one go.
		if (pagesLoaded == 1 || !hasMore || !loadEverything) {
			refreshRoom();
		}
		scrollTo(scrollY);
	}

	private function endOfList():Void {
		pageLoading = false;
		hasMore = false;
		hideLoading();
		scrollTo(scrollY);
	}

	/**
		The server refuses quick bursts of searches ("Slow down a bit, yo."), so wait
		and ask for the same page again. After any other error, scrolling retries.
	**/
	private function loadFailed(message:String):Void {
		pageLoading = false;
		refreshRoom();
		if (message != null && message.indexOf("Slow down") >= 0) {
			retryTimer = new Timer(RETRY_MS, 1);
			retryTimer.addEventListener(TimerEvent.TIMER_COMPLETE, onRetry);
			retryTimer.start();
			return;
		}
		hideLoading();
		showStatus();
	}

	private function onRetry(?_:TimerEvent):Void {
		startRequest();
	}

	private function cancelRetry():Void {
		if (retryTimer != null) {
			retryTimer.stop();
			retryTimer.removeEventListener(TimerEvent.TIMER_COMPLETE, onRetry);
			retryTimer = null;
		}
	}

	/** Empty the list and load it again from the top (a new search). */
	private function restart():Void {
		cancelShowCoursesTimer();
		cancelRetry();
		asyncGuard.remove();
		asyncGuard = new AsyncRemovalGuard();
		removeLevels();
		pagesLoaded = 0;
		hasMore = true;
		forgetScroll();
		scrollTo(0);
		startRequest();
	}

	/**
		Ask the server who is waiting in these levels. It only answers for levels we
		already have, so this repeats after each page. Re-entering the room would
		also drop the player out of a level they are waiting in, so hold off then.
	**/
	private function refreshRoom():Void {
		if (!roomIsStale) {
			return;
		}
		for (item in levelItems) {
			if (item.hasLocalPlayer()) {
				return;
			}
		}
		roomIsStale = false;
		LobbySocket.write("set_right_room`" + (mode == "favorites" ? "search" : mode));
	}

	private function addHeader(title:String):Void {
		if (contentHeight > 0) {
			contentHeight += SECTION_GAP;
		}
		var field = makeText(13, true);
		field.x = 2;
		field.y = contentHeight + 3;
		field.width = LIST_WIDTH - 4;
		field.text = title;
		holder.addChild(field);

		var lineX = field.x + field.textWidth + 10;
		holder.graphics.lineStyle(1, 0x1F4D2B, 0.4);
		holder.graphics.moveTo(lineX, contentHeight + 13);
		holder.graphics.lineTo(LIST_WIDTH - 6, contentHeight + 13);
		contentHeight += HEADER_HEIGHT;
	}

	private function makeText(size:Int, bold:Bool):TextField {
		var field = new TextField();
		field.defaultTextFormat = new TextFormat(NativeAssets.font(FontAsset.Interface), size, 0x1F4D2B, bold);
		field.selectable = false;
		field.mouseEnabled = false;
		field.height = 20;
		return field;
	}

	private function removeLevels():Void {
		for (item in levelItems) {
			item.remove();
		}
		levelItems = [];
		loadedIds = new Map();
		contentHeight = 0;
		if (holder != null) {
			holder.removeChildren();
			holder.graphics.clear();
			if (statusField != null) {
				holder.addChild(statusField);
			}
		}
	}

	// ---- scrolling -------------------------------------------------------

	private function viewHeight():Float {
		return LIST_BOTTOM - listTop;
	}

	/** Height of the whole list, counting pages that haven't arrived as full ones. */
	private function fullHeight():Float {
		var height = contentHeight;
		if (hasMore && pagesLoaded > 0) {
			for (page in pagesLoaded + 1...pageCount + 1) {
				height += Math.ceil(pageSize / LevelGridLayout.COLUMNS) * LevelGridLayout.ROW_HEIGHT;
				if (sectionTitle(page) != null) {
					height += SECTION_GAP + HEADER_HEIGHT;
				}
			}
		}
		return height;
	}

	private function maxScroll():Float {
		return Math.max(0, fullHeight() - viewHeight());
	}

	private function onWheel(event:MouseEvent):Void {
		scrollTo(scrollY - wheelDistance(event.delta));
	}

	/**
		Most browsers report the wheel in screen pixels, so convert those to game
		pixels. Firefox reports a mouse notch as 3 lines instead.
	**/
	private function wheelDistance(delta:Float):Float {
		if (Math.abs(delta) == 3 || stage == null || stage.window == null) {
			return delta > 0 ? WHEEL_STEP : -WHEEL_STEP;
		}
		var screenPixels = stage.window.width * stage.window.scale;
		return delta * GAME_WIDTH / screenPixels;
	}

	private function onScrollBar(value:Float):Void {
		scrollTo(value);
	}

	private function scrollTo(y:Float):Void {
		var furthest = maxScroll();
		// Before the first page arrives there is nothing to limit a remembered position.
		scrollY = Math.max(0, pagesLoaded == 0 ? y : Math.min(furthest, y));
		holder.y = -scrollY;

		// Hide levels outside the window so a long list stays cheap to draw.
		for (item in levelItems) {
			item.visible = item.y + LevelGridLayout.ROW_HEIGHT > scrollY && item.y < scrollY + viewHeight();
		}
		if (scrollBar != null) {
			// The scroll bar rebuilds its artwork on every change, so skip needless ones.
			if (scrollBar.maximum != furthest) {
				scrollBar.visible = furthest > 0;
				scrollBar.setScrollProperties(viewHeight(), 0, furthest);
			}
			if (scrollBar.value != scrollY) {
				scrollBar.value = scrollY;
			}
		}
		loadMoreIfNeeded();
		showStatus();
	}

	/** "Loading more levels..." wherever the loaded levels run out, if that's in view. */
	private function showStatus():Void {
		if (statusField == null) {
			return;
		}
		statusField.visible = hasMore && pagesLoaded > 0 && scrollY + viewHeight() > contentHeight;
		if (statusField.visible) {
			var text = pageLoading || retryTimer != null ? "Loading more levels..." : "Couldn't load more levels. Scroll to try again.";
			if (statusField.text != text) {
				statusField.text = text;
			}
			statusField.y = Math.max(contentHeight + 14, scrollY + viewHeight() / 2);
		}
	}

	private function forgetScroll():Void {
		scrollY = 0;
	}

	public function getPageNum():Int {
		return pageNum;
	}

	private function onTestLevelAccess(_:Array<String>):Void {
		for (item in levelItems) {
			item.testAccess();
		}
	}

	override public function remove():Void {
		Memory.set("courseScroll" + mode, scrollY);
		asyncGuard.remove();
		cancelShowCoursesTimer();
		cancelRetry();
		CommandHandler.commandHandler.defineCommand("testLevelAccess", null);
		if (list != null) {
			list.removeEventListener(MouseEvent.MOUSE_WHEEL, onWheel);
		}
		if (scrollBar != null) {
			scrollBar.dispose();
			scrollBar = null;
		}
		removeLevels();
		if (loading != null) {
			loading.dispose();
			loading = null;
		}
		onTeardown();
		super.remove();
	}

	private function onTeardown():Void {}

	private function scheduleShowCourses(levels:Array<CampaignLevelInfo>):Void {
		cancelShowCoursesTimer();
		pendingShowCoursesLevels = levels;
		showCoursesTimer = new Timer(250, 1);
		showCoursesTimer.addEventListener(TimerEvent.TIMER_COMPLETE, onShowCoursesTimer);
		showCoursesTimer.start();
	}

	private function onShowCoursesTimer(?_:TimerEvent):Void {
		var levels = pendingShowCoursesLevels;
		cancelShowCoursesTimer();
		if (levels != null) {
			renderCourses(levels);
		}
	}

	private function cancelShowCoursesTimer():Void {
		if (showCoursesTimer != null) {
			showCoursesTimer.stop();
			showCoursesTimer.removeEventListener(TimerEvent.TIMER_COMPLETE, onShowCoursesTimer);
			showCoursesTimer = null;
		}
		pendingShowCoursesLevels = null;
	}

	public function levelItemCountForTests():Int {
		return levelItems.length;
	}

	public function levelItemForTests(index:Int):Null<LevelItem> {
		return index >= 0 && index < levelItems.length ? levelItems[index] : null;
	}

	public function loadingVisibleForTests():Bool {
		return loading != null && loading.visible;
	}

	public function loadingGraphicForTests():Null<LoadingView> {
		return loading;
	}
}
