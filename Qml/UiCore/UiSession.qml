import QtQuick

import GitEase
import GitEase_Style

import "../Core/Controllers"
/*! ***********************************************************************************************
 * UiSession
 * Main UI session manager that coordinates application controllers and models
 * ************************************************************************************************/
QtObject {
    id: root

    /* Property Declarations
     * ****************************************************************************************/
    property AppModel             appModel:             AppModel {}

    property GitStateNotifier     gitStateNotifier:     GitStateNotifier {}

    property Binding              repositoryColorBinding: Binding {
        target:   Style
        property: "repositoryColor"
        value: {
            let repo = root.appModel.currentRepository
            if (!repo)
                return "transparent"
            return root.repositoryController.isValidRepoColor(repo.color)
                    ? repo.color
                    : root.repositoryController.repoColor(repo.path)
        }
    }

    property IdentityGuard        identityGuard:        IdentityGuard {
        userProfileController: root.userProfileController
        prompt:                root.popups?.identityPromptPopup ?? null
    }

    property GuideController      guideController:      GuideController {
        appModel: root.appModel
    }

    property WindowController   windowController:   WindowController    {}

    property ActivityController activityController: ActivityController {}

    property RepositoryController repositoryController: RepositoryController {
        appModel: root.appModel

        notificationController: root.notificationController

        onCurrentRepoChanged: {
            branchController.currentRepo = currentRepo
            remoteController.currentRepo = currentRepo
            commitController.currentRepo = currentRepo
            statusController.currentRepo = currentRepo
            bundleController.currentRepo = currentRepo
            configController.currentRepo = currentRepo
            stashController.currentRepo = currentRepo
            mergeController.currentRepo = currentRepo
            rebaseController.currentRepo = currentRepo
            cherryPickController.currentRepo = currentRepo
            conflictController.currentRepo = currentRepo
            tagController.currentRepo = currentRepo
            ignoreController.currentRepo = currentRepo
            gitTreeController.currentRepo = currentRepo
            pluginController.currentRepo = currentRepo
            resetController.currentRepo = currentRepo
            terminalController.currentRepo = currentRepo

            gitStateNotifier.notifyChanged()
        }

        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }

        onRepositorySelected: function(repo) {
            if (repo && repo.name) {
                root.notificationController.currentRepositoryKey = repo.name
            } else {
                root.notificationController.currentRepositoryKey = ""
            }
        }

        onRepositoryClosed: function(repo) {
            root.terminalController.closeSession(repo.cppObjectPtr)
        }
    }

    property BranchController branchController: BranchController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property RemoteController remoteController: RemoteController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }

        onFetchFinished: gitStateNotifier.notifyChanged()
        onPullFinished:  gitStateNotifier.notifyChanged()
        onPushFinished:  gitStateNotifier.notifyChanged()
    }

    property CommitController commitController: CommitController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property StatusController statusController: StatusController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property BundleController bundleController: BundleController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property ConfigController configController: ConfigController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property StashController  stashController : StashController  {
        statusController: root.statusController
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property IgnoreController ignoreController: IgnoreController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property TagController tagController: TagController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }

        onPushTagFinished:       gitStateNotifier.notifyChanged()
        onPushDeleteTagFinished: gitStateNotifier.notifyChanged()
    }

    property GitTreeController gitTreeController: GitTreeController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property UserProfileController userProfileController: UserProfileController {
        appModel: root.appModel
        configController: root.configController
        notificationController: root.notificationController
    }

    property ShellController shellController: ShellController {
        repositoryController : root.repositoryController
        notificationController: root.notificationController
    }

    property NotificationController notificationController: NotificationController {
        fileIO: root.appModel.fileIO
        appSettings: root.appModel.appSettings
    }

    property MergeController mergeController: MergeController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property RebaseController rebaseController: RebaseController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property CherryPickController cherryPickController: CherryPickController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property ResetController resetController: ResetController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property ConflictController conflictController: ConflictController {
        onGitCommandGenerated: function(command){
            activityController.addActivity(command)
            gitStateNotifier.reportCommand(command)
        }
    }

    property PluginController pluginController: PluginController {
        notificationController: root.notificationController
        appModel:               root.appModel
        networkController:      root.networkController
        pageController:         root.pageController
        commitController:       root.commitController
        branchController:       root.branchController
        remoteController:       root.remoteController
        mergeController:        root.mergeController
    }

    property NetworkController networkController: NetworkController {}

    property SshKeyController sshKeyController: SshKeyController {}

    property UpdateController updateController: UpdateController {
        networkController: root.networkController
        notificationController: root.notificationController
    }

    property TerminalController terminalController: TerminalController {
        onGitStateChanged: gitStateNotifier.notifyChanged()
    }

    property TextDirectionController textDirectionController: TextDirectionController {}

    property LayoutController layoutController: LayoutController {
        appModel: root.appModel
    }

    property UiSessionPopups      popups

    // Injected by MainWindow after the SwipeView is ready; forwarded into PluginController
    // so page plugins can add themselves to the navigation rail.
    property var pageController: null

    property RemoteOperationsSession remoteOperationsSession: RemoteOperationsSession {
        remoteController:        root.remoteController
        tagController:           root.tagController
        repositoryController:    root.repositoryController
        branchController:        root.branchController
        notificationController:  root.notificationController
        gitStateNotifier:        root.gitStateNotifier
        userAuthenticationPopup: root.popups?.userAuthenticationPopup ?? null
        fetchSummaryPopup:       root.popups?.fetchSummaryPopup ?? null
        remoteTargetPopup:       root.popups?.remoteTargetPopup ?? null
        confirmDialog:           root.popups?.remoteConfirmDialog ?? null
        appModel:                root.appModel

        onFetchCompleted: root.gitStateNotifier.notifyChanged()
    }
}

