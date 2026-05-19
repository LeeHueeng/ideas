import SwiftUI

struct RootView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Group {
            switch appState.route {
            case .home:
                HomeView()
            case .project(let id):
                if appState.projects.contains(where: { $0.id == id }) {
                    ProjectDashboardView(projectID: id)
                        .id(id)
                } else {
                    HomeView()
                }
            }
        }
        .sheet(isPresented: $appState.showCLISettings) {
            CLISettingsSheet()
                .environmentObject(appState)
                .frame(minWidth: 720, minHeight: 480)
        }
        .sheet(isPresented: $appState.showNewProjectSheet) {
            NewProjectSheet()
                .environmentObject(appState)
        }
    }
}
