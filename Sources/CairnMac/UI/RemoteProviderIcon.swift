import GitCore
import SwiftUI

/// Monochrome template icon for a Git hosting provider (GitHub, GitLab, Azure DevOps, Bitbucket, etc.),
/// falling back to a cloud SF Symbol for local or unrecognized remotes.
struct RemoteProviderIcon: View {
    let provider: GitHostingProvider?
    var size: CGFloat = Layout.refBadgeIconSize
    var fallbackSystemImage: String = "cloud"
    var useSystemFontForFallback: Bool = false

    var body: some View {
        switch provider {
        case .github:
            GitHubMarkShape()
                .fill(.foreground)
                .frame(width: size, height: size)
        case .gitlab:
            GitLabMarkShape()
                .fill(.foreground)
                .frame(width: size, height: size)
        case .azureDevOps:
            AzureDevOpsMarkShape()
                .fill(.foreground)
                .frame(width: size, height: size)
        case .bitbucket:
            BitbucketMarkShape()
                .fill(.foreground, style: FillStyle(eoFill: true))
                .frame(width: size, height: size)
        case .codeberg:
            Image(systemName: "mountain.2.fill")
                .font(.system(size: size, weight: .semibold))
        case .gitea:
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: size, weight: .semibold))
        case .gitee:
            Image(systemName: "globe.asia.australia.fill")
                .font(.system(size: size, weight: .semibold))
        case .sourcehut, .awsCodeCommit:
            Image(systemName: "server.rack")
                .font(.system(size: size, weight: .semibold))
        case nil:
            if useSystemFontForFallback {
                Image(systemName: fallbackSystemImage)
            } else {
                Image(systemName: fallbackSystemImage)
                    .font(.system(size: size, weight: .semibold))
            }
        }
    }
}

/// Official GitHub Invertocat mark (0...1050 coordinate space).
private struct GitHubMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 1050.0
        let dx = rect.minX + (rect.width - 1050.0 * scale) * 0.5
        let dy = rect.minY + (rect.height - 1024.0 * scale) * 0.5
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var path = Path()
        path.move(to: p(525, 0))
        path.addCurve(to: p(0, 525), control1: p(235, 0), control2: p(0, 235))
        path.addCurve(to: p(359, 1023), control1: p(0, 757), control2: p(150, 954))
        path.addCurve(to: p(395, 998), control1: p(385, 1028), control2: p(395, 1012))
        path.addCurve(to: p(394, 901), control1: p(395, 986), control2: p(394, 944))
        path.addCurve(to: p(218, 838), control1: p(248, 932), control2: p(218, 838))
        path.addCurve(to: p(160, 762), control1: p(195, 777), control2: p(160, 762))
        path.addCurve(to: p(163, 730), control1: p(112, 730), control2: p(163, 730))
        path.addCurve(to: p(244, 784), control1: p(216, 733), control2: p(244, 784))
        path.addCurve(to: p(397, 827), control1: p(291, 864), control2: p(367, 841))
        path.addCurve(to: p(430, 757), control1: p(401, 793), control2: p(415, 770))
        path.addCurve(to: p(191, 498), control1: p(314, 745), control2: p(191, 700))
        path.addCurve(to: p(245, 357), control1: p(191, 441), control2: p(212, 394))
        path.addCurve(to: p(250, 218), control1: p(240, 344), control2: p(222, 290))
        path.addCurve(to: p(394, 272), control1: p(250, 218), control2: p(294, 204))
        path.addCurve(to: p(525, 255), control1: p(436, 261), control2: p(481, 255))
        path.addCurve(to: p(656, 272), control1: p(569, 255), control2: p(615, 261))
        path.addCurve(to: p(801, 217), control1: p(756, 203), control2: p(801, 217))
        path.addCurve(to: p(806, 356), control1: p(830, 289), control2: p(811, 343))
        path.addCurve(to: p(860, 497), control1: p(840, 393), control2: p(860, 439))
        path.addCurve(to: p(620, 756), control1: p(860, 699), control2: p(737, 743))
        path.addCurve(to: p(656, 853), control1: p(639, 773), control2: p(656, 804))
        path.addCurve(to: p(655, 997), control1: p(656, 923), control2: p(655, 980))
        path.addCurve(to: p(691, 1022), control1: p(655, 1011), control2: p(665, 1027))
        path.addCurve(to: p(1050, 524), control1: p(900, 952), control2: p(1050, 756))
        path.addCurve(to: p(525, 0), control1: p(1050, 235), control2: p(814, 0))
        path.closeSubpath()
        return path
    }
}

/// Official GitLab Tanuki geometric silhouette (0...24 coordinate space).
private struct GitLabMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let dx = rect.minX + (rect.width - 24.0 * scale) * 0.5
        let dy = rect.minY + (rect.height - 24.0 * scale) * 0.5
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var path = Path()
        path.move(to: p(4.55, 1.8))
        path.addLine(to: p(7.75, 11.4))
        path.addLine(to: p(16.25, 11.4))
        path.addLine(to: p(19.45, 1.8))
        path.addLine(to: p(22.65, 11.4))
        path.addLine(to: p(23.35, 13.55))
        path.addLine(to: p(12.0, 21.8))
        path.addLine(to: p(0.65, 13.55))
        path.addLine(to: p(1.35, 11.4))
        path.closeSubpath()
        return path
    }
}

/// Official Azure DevOps ribbon mark (0...24 coordinate space).
private struct AzureDevOpsMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let dx = rect.minX + (rect.width - 24.0 * scale) * 0.5
        let dy = rect.minY + (rect.height - 24.0 * scale) * 0.5
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var path = Path()
        // Right & bottom ribbon
        path.move(to: p(22.0, 18.0))
        path.addLine(to: p(17.0, 22.0))
        path.addLine(to: p(9.0, 19.0))
        path.addLine(to: p(9.0, 22.0))
        path.addLine(to: p(4.81, 16.25))
        path.addLine(to: p(17.72, 17.30))
        path.addLine(to: p(17.72, 6.34))
        path.addLine(to: p(22.0, 5.65))
        path.closeSubpath()

        // Left & top ribbon
        path.move(to: p(4.81, 16.25))
        path.addLine(to: p(4.81, 8.96))
        path.addLine(to: p(17.72, 6.34))
        path.addLine(to: p(10.6, 2.0))
        path.addLine(to: p(10.6, 4.84))
        path.addLine(to: p(3.97, 6.76))
        path.addLine(to: p(2.0, 9.38))
        path.addLine(to: p(2.0, 15.07))
        path.closeSubpath()
        return path
    }
}

/// Official Bitbucket geometric bucket mark (0...24 coordinate space, even-odd fill).
private struct BitbucketMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let dx = rect.minX + (rect.width - 24.0 * scale) * 0.5
        let dy = rect.minY + (rect.height - 24.0 * scale) * 0.5
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var path = Path()
        path.move(to: p(1.5, 3.0))
        path.addLine(to: p(22.5, 3.0))
        path.addLine(to: p(19.8, 20.5))
        path.addLine(to: p(4.2, 20.5))
        path.closeSubpath()

        path.move(to: p(8.8, 9.5))
        path.addLine(to: p(15.2, 9.5))
        path.addLine(to: p(14.3, 15.0))
        path.addLine(to: p(9.7, 15.0))
        path.closeSubpath()
        return path
    }
}
