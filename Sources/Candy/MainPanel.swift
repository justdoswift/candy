import SwiftUI
import CandyKit

struct MainPanel: View {
    @ObservedObject var store: AppStore

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 620
            VStack(spacing: 0) {
                HStack {
                    Text(store.state.panelTitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                }
                .frame(height: 15)
                .padding(.top, 10)

                TranscriptView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                ComposerView(store: store, narrow: narrow)
            }
            .padding(.horizontal, narrow ? 16 : 24)
            .frame(maxWidth: 840)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(red: 1, green: 252/255, blue: 244/255, opacity: 0.75), lineWidth: 1))
        .shadow(color: Color(red: 60/255, green: 56/255, blue: 48/255, opacity: 40/255), radius: 9, x: 0, y: 3)
    }
}
