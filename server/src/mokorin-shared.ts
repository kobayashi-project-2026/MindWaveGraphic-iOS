// mokorin-shared.ts
// もこりんの表情・動作の許可値（友達の原本 app.py / script.js と同じ。third_party/mokorin_friend_source）。
// /v1/chat と /v1/context-assist で共有する（循環 import を避けるため独立したファイル）
export const MOKORIN_EMOTIONS = ["happy", "calm", "sad", "sleepy"] as const;
export const MOKORIN_ACTIONS = ["wave", "jump", "nod"] as const;
