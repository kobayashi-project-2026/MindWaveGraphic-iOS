import SwiftUI

struct GlobalMenuBarModifier: ViewModifier {
    @EnvironmentObject var navManager: AppNavigationManager

    func body(content: Content) -> some View {
        ZStack(alignment: .topTrailing) {
            // メインとなる画面コンテンツ
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // タイトル画面以外で右上に共通メニューバーを表示。
            // 改善タブは上部バーの右端に同じメニューを置く（浮かせると小さい画面で内容と重なるため）
            if navManager.currentScreen != .title, navManager.currentScreen != .improvement {
                GlobalMenuButton()
                    .padding(.top, 12)
                    .padding(.trailing, 18)
                    .padding(.top, 34) // Safe Area (Dynamic Island) 考慮
            }
        }
    }
}

/// 共通メニューのボタン（右上に浮かせる・画面の上部バーに置く の両方で使う）
struct GlobalMenuButton: View {
    @EnvironmentObject var navManager: AppNavigationManager
    // 「確認」「フィードバック」は保存済みのガイド記録が必要なため、履歴の有無で有効/無効を切り替える
    @EnvironmentObject var historyStore: GuideHistoryStore
    var iconSize: CGFloat = 28

    var body: some View {
        Menu {
            Section("主要画面") {
                menuButton(.dialogue, label: "計測前の状況確認")
                menuButton(.tensionGraphic, label: "緊張グラフィック")
                menuButton(.improvement, label: "改善（ワーク）")
                menuButton(.aiChat, label: "もこりんと対話")
            }

            Section("直近のセッション") {
                menuButton(.confirmation, label: "結果の確認")
                menuButton(.feedback, label: "フィードバック")
            }

            Section("記録・環境設定") {
                menuButton(.pastLogs, label: "履歴")
                menuButton(.settings, label: "設定")
            }

            Section {
                Button(role: .destructive) {
                    navManager.navigate(to: .title)
                } label: {
                    Label("タイトルへ戻る", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.circle.fill")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
                .shadow(color: Color.black.opacity(0.5), radius: 4, x: 0, y: 2)
        }
        .accessibilityLabel("共通メニュー")
        .accessibilityIdentifier("global_menu_button")
    }

    /// メニュー項目。現在表示中の画面にはチェックを付け、記録が必要な画面は記録がなければ無効化する。
    @ViewBuilder
    private func menuButton(_ screen: AppScreen, label: String) -> some View {
        let isCurrent = navManager.currentScreen == screen
        Button {
            navManager.navigate(to: screen)
        } label: {
            Label(label, systemImage: isCurrent ? "checkmark" : screen.iconName)
        }
        .disabled(screen.requiresSessionRecord && historyStore.records.isEmpty)
    }
}

extension View {
    /// 全画面の右上に共通メニューバーを付与するモディファイア
    func withGlobalMenuBar() -> some View {
        self.modifier(GlobalMenuBarModifier())
    }
}

// A presentation owns its handle so chat can close back to the same form or exercise.
extension EnvironmentValues {
    @Entry var mokorinRoute: ((AppScreen) -> Void)? = nil
}

struct MokorinHandle: ViewModifier {
    @Environment(\.mokorinRoute) private var route
    @State private var showingChat = false
    @State private var nextScreen: AppScreen?

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Image(systemName: "chevron.compact.up")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 72, height: 22)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 6).onEnded { drag in
                        let lift = -drag.translation.height
                        if lift >= 16 && lift > abs(drag.translation.width) { showingChat = true }
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("もこりんと対話")
                    .accessibilityHint("上にスライドして開きます")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { showingChat = true }
                    .accessibilityIdentifier("mokorin_pull_handle")
            }
            .sheet(isPresented: $showingChat, onDismiss: {
                if let nextScreen {
                    self.nextScreen = nil
                    route?(nextScreen)
                }
            }) {
                AppModalDestinationView(modal: .aiChat,
                    closeDrawer: { showingChat = false },
                    drawerRoute: route == nil ? nil : { destination in
                        nextScreen = destination
                        showingChat = false
                    })
            }
    }
}

private struct MokorinPresentedLayer: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mokorinRoute) private var parentRoute
    @State private var nextScreen: AppScreen?

    func body(content: Content) -> some View {
        content.modifier(MokorinHandle())
            .environment(\.mokorinRoute, parentRoute == nil ? nil : { destination in
                nextScreen = destination
                dismiss()
            })
            .onDisappear {
                if let nextScreen {
                    self.nextScreen = nil
                    parentRoute?(nextScreen)
                }
            }
    }
}

extension View {
    func mokorinSheet<Presented: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                       @ViewBuilder content: @escaping () -> Presented) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().modifier(MokorinPresentedLayer())
        }
    }

    func mokorinCover<Presented: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                        @ViewBuilder content: @escaping () -> Presented) -> some View {
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
            content().modifier(MokorinPresentedLayer())
        }
    }

    func mokorinCover<Item: Identifiable, Presented: View>(item: Binding<Item?>,
                                        @ViewBuilder content: @escaping (Item) -> Presented) -> some View {
        fullScreenCover(item: item) { item in content(item).modifier(MokorinPresentedLayer()) }
    }
}
