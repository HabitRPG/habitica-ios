//
//  PartyDetailViewController.swift
//  Habitica
//
//  Created by Phillip Thelen on 01.05.18.
//  Copyright © 2018 HabitRPG Inc. All rights reserved.
//

import UIKit
import Habitica_Models
import ReactiveSwift
import SwiftUI
import Habitica_Database

class PartyDetailViewController: GroupDetailViewController {
    
    private let inventoryRepository = InventoryRepository()
    private let configRepository = ConfigRepository.shared

    @IBOutlet weak var membersStackview: CollapsibleStackView!
    
    @IBOutlet weak var invitationsListView: GroupInvitationListView!
    @IBOutlet weak var mainStackView: UIStackView!
    @IBOutlet weak var questStackView: CollapsibleStackView!
    @IBOutlet weak var questStackViewTitle: CollapsibleTitle!
    @IBOutlet weak var questContentStackView: SeparatedStackView!
    @IBOutlet weak var startQuestButton: UIButton!
    @IBOutlet weak var questInvitationButtons: UIView!
    @IBOutlet weak var questInvitationRejectButton: UIButton!
    @IBOutlet weak var questInvitationAcceptButton: UIButton!
    @IBOutlet weak var questInvitationUserView: UIView!
    @IBOutlet weak var questInvitationUserAvatarView: AvatarView!
    @IBOutlet weak var questInvitationuserLabel: UILabel!
    @IBOutlet weak var questMechanicsButton: UIButton!
    @IBOutlet weak var questTitleView: UIView!
    @IBOutlet weak var questTitleContentView: QuestTitleView!
    @IBOutlet weak var questTitleDisclosureView: UIImageView!
    @IBOutlet weak var questTitleSeparator: UIView!
    @IBOutlet weak var challengesStackView: CollapsibleStackView!
    @IBOutlet weak var partyQuestView: PartyQuestView!
    @IBOutlet weak var mainStackviewOffset: NSLayoutConstraint!
    @IBOutlet weak var partyChallengesButton: UIButton!
    
    @IBOutlet weak var membersTitleView: CollapsibleTitle!
    @IBOutlet weak var descriptionTitleView: CollapsibleTitle!
    @IBOutlet weak var challengesTitleView: CollapsibleTitle!
    @IBOutlet weak var inviteMemberButton: UIButton!
    
    var fetchMembersDisposable: Disposable?
    var questStateDisposable: CompositeDisposable?
    
    private var members: [MemberProtocol] = []
    private var invitations: [MemberProtocol] = []
    private var finishedInitialLoad = false
    private var selectedMember: MemberProtocol?

    private var isLeader: Bool {
        return groupProperty.value?.leaderID == userRepository.currentUserId
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        if let scrollView = scrollView {
            for constraint in scrollView.constraints where constraint.firstItem === mainStackView || constraint.secondItem === mainStackView {
                let attrs: [NSLayoutConstraint.Attribute] = [.leading, .trailing, .width, .left, .right]
                if attrs.contains(constraint.firstAttribute) || attrs.contains(constraint.secondAttribute) {
                    constraint.isActive = false
                }
            }
            mainStackView.leadingAnchor.constraint(equalTo: scrollView.safeAreaLayoutGuide.leadingAnchor, constant: 16).isActive = true
            mainStackView.trailingAnchor.constraint(equalTo: scrollView.safeAreaLayoutGuide.trailingAnchor, constant: -16).isActive = true
        }

        if let groupNameLabel = self.groupNameLabel {
            mainStackView.setCustomSpacing(16, after: groupNameLabel)
        }

        questContentStackView.separatorColor = .clear
        
        questInvitationUserAvatarView.showPet = false
        questInvitationUserAvatarView.showMount = false
        questInvitationUserAvatarView.size = .compact
        
        questTitleDisclosureView.image = HabiticaIcons.imageOfDisclosureArrow
        questTitleView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openQuestDetailView)))
                
        disposable.inner.add(userRepository.getUser().on(value: {[weak self] user in
            self?.update(user: user)
        }).start())
        
        disposable.inner.add(groupProperty.producer.skipNil()
            .filter({ $0.isValid })
            .map({ (group) -> String? in
                return group.id
            })
            .skipNil()
            .skipRepeats()
            .observe(on: QueueScheduler.main)
            .flatMap(.latest, {[weak self] groupID in
                return self?.socialRepository.getGroupMembers(groupID: groupID).flatMapError({ (_) -> SignalProducer<ReactiveResults<[MemberProtocol]>, Never> in
                    return SignalProducer.empty
                }).combineLatest(with: self?.socialRepository.retrieveGroupInvites(groupID: groupID) ?? Signal.empty) ?? SignalProducer.empty
            }).on(value: {[weak self] (members, invites) in
                self?.members = members.value
                if let invites = invites {
                    self?.invitations = invites
                }
                self?.set(members: members.value, invites: self?.invitations)
                self?.finishedInitialLoad = true
        }).start())
        
        if configRepository.value(for: .enablePartyChallengeDisplay) {
            partyChallengesButton.isHidden = true
            disposable.inner.add(groupProperty.producer.skipNil()
                .filter({ $0.isValid })
                .map({ $0.id })
                .skipNil()
                .skipRepeats()
                .observe(on: QueueScheduler.main)
                .on(value: {[weak self] groupID in
                    self?.socialRepository.retrieveGroupChallenges(groupID: groupID).observeCompleted {}
                })
                    .flatMap(.latest, {[weak self] groupID in
                        return self?.socialRepository.getChallenges(predicate: NSPredicate(format: "groupID == %@", groupID))
                            .flatMapError({ _ in SignalProducer<ReactiveResults<[ChallengeProtocol]>, Never>.empty }) ?? SignalProducer.empty
                    }).on(value: {[weak self] challenges in
                        self?.set(challenges: challenges.value)
                    }).start())
        }
        #if !targetEnvironment(macCatalyst)
        let refreshControl = HabiticaRefresControl()
        refreshControl.addTarget(self, action: #selector(refresh), for: UIControl.Event.valueChanged)
        #endif
    }
    
    @objc
    private func refresh() {
        disposable.inner.add(socialRepository.retrieveGroup(groupID: groupID ?? "party")
            .flatMap(.latest, { group in
                if let groupID = group?.id {
                    self.socialRepository.retrieveGroupChallenges(groupID: groupID).observeCompleted {}
                }
                return self.socialRepository.retrieveGroupMembers(groupID: self.groupID ?? "party")
            })
            .observeCompleted {
                self.scrollView?.refreshControl?.endRefreshing()
            })
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if finishedInitialLoad {
            if let groupID = groupProperty.value?.id {
                socialRepository.retrieveGroupChallenges(groupID: groupID).observeCompleted {}
            }
            socialRepository.retrieveGroupInvites(groupID: groupID ?? "").observeValues { invites in
                if let invites = invites {
                    self.invitations = invites
                }
                self.set(members: self.members, invites: self.invitations)
            }
        }
    }
    
    override func applyTheme(theme: Theme) {
        super.applyTheme(theme: theme)
        
        partyChallengesButton.backgroundColor = theme.windowBackgroundColor
        partyChallengesButton.setTitleColor(theme.tintColor, for: .normal)
        questContentStackView.backgroundColor = theme.windowBackgroundColor
        questContentStackView.cornerRadius = UIConstants.largeCornerRadius
        inviteMemberButton.backgroundColor = theme.windowBackgroundColor
        inviteMemberButton.setTitleColor(theme.tintColor, for: .normal)
        startQuestButton.backgroundColor = theme.windowBackgroundColor
        startQuestButton.setTitleColor(theme.tintColor, for: .normal)
        startQuestButton.cornerRadius = UIConstants.largeCornerRadius
        groupDescriptionTextView?.backgroundColor = theme.windowBackgroundColor
        questTitleSeparator.backgroundColor = theme.separatorColor
        questMechanicsButton.backgroundColor = nil
        questMechanicsButton.setTitleColor(theme.tintColor, for: .normal)
        
        challengesStackView.applyTheme(theme: theme)
        membersStackview.applyTheme(theme: theme)
        questContentStackView.applyTheme(theme: theme)
        questStackView.applyTheme(theme: theme)
        
        questStackView.backgroundColor = theme.contentBackgroundColor
        groupDescriptionStackView?.backgroundColor = theme.contentBackgroundColor
        challengesStackView.backgroundColor = theme.contentBackgroundColor
        membersStackview.backgroundColor = theme.contentBackgroundColor
        
        leaveButton?.titleLabel?.font = UIFontMetrics.default.scaledSystemFont(ofSize: 17, ofWeight: .semibold)
        leaveButton?.tintColor = theme.errorColor
    }
    
    override func populateText() {
        descriptionTitleView.text = L10n.Party.partyDescription
        challengesTitleView.text = L10n.Titles.challenges
        membersTitleView.text = L10n.Groups.members
        partyChallengesButton.setTitle(L10n.Party.partyChallenges, for: .normal)
        inviteMemberButton.setTitle(L10n.Groups.findMembers, for: .normal)
        startQuestButton.setTitle(L10n.Party.startQuest, for: .normal)
        questInvitationAcceptButton.setTitle(L10n.accept, for: .normal)
        questInvitationRejectButton.setTitle(L10n.reject, for: .normal)
        questMechanicsButton.setTitle(L10n.questMechanics, for: .normal)
    }
    
    deinit {
        if let disposable = fetchMembersDisposable, !disposable.isDisposed {
            disposable.dispose()
        }
        if let disposable = questStateDisposable, !disposable.isDisposed {
            disposable.dispose()
        }
    }

    private func set(members: [MemberProtocol], invites: [MemberProtocol]?) {
        for view in membersStackview.arrangedSubviews where view.tag == 1000 {
            view.removeFromSuperview()
        }
        let memberListView = MemberList(members: members, invites: invites, isLeader: isLeader, onTap: {[weak self] member in
            self?.selectedMember = member
            self?.perform(segue: StoryboardSegue.Social.userProfileSegue)
        }, onMoreTap: {[weak self] member in
            let sheet = HostingBottomSheetController(rootView: BottomSheetMenu(Text(member.profile?.name ?? ""), menuItems: {
                BottomSheetMenuitem(title: L10n.writeMessage) {
                    let viewController = StoryboardScene.Social.inboxChatNavigationController.instantiate()
                    (viewController.topViewController as? InboxChatViewController)?.userID = member.id
                    (viewController.topViewController as? InboxChatViewController)?.username = member.username
                    self?.present(viewController, animated: true, completion: nil)
                }
                if self?.isLeader == true && self?.groupProperty.value?.leaderID != member.id {
                    BottomSheetMenuitem(title: L10n.transferOwnership) {
                        self?.showTransferOwnershipDialog(memberID: member.id ?? "", displayName: member.profile?.name ?? "")
                    }
                    BottomSheetMenuitem(title: L10n.Party.removeFromParty) {
                        self?.showRemoveMemberDialog(memberID: member.id ?? "", displayName: member.profile?.name ?? "")

                    }
                }
            }))
            sheet.show()
        })
        let controller = UIHostingController(rootView: memberListView)
        controller.view.backgroundColor = .clear
        addChild(controller)
        controller.view.tag = 1000
        membersStackview.addArrangedSubview(controller.view)
        controller.didMove(toParent: self)
    }
    
    private func set(challenges: [ChallengeProtocol]) {
        for view in challengesStackView.arrangedSubviews where view.tag == 1001 {
            view.removeFromSuperview()
        }
        let list = PartyChallengeList(challenges: challenges) { challenge in
            if let id = challenge.id {
                _ = RouterHandler.shared.handle(urlString: "/challenges/\(id)")
            }
        }
        let controller = UIHostingController(rootView: list)
        controller.view.backgroundColor = .clear
        addChild(controller)
        controller.view.tag = 1001
        challengesStackView.addArrangedSubview(controller.view)
        controller.didMove(toParent: self)
    }

    override func updateData(group: GroupProtocol) {
        super.updateData(group: group)
        
        updateQuestStateInfo(questState: group.quest)
    }
    
    private func updateQuestStateInfo(questState: QuestStateProtocol?) {
        if let disposable = questStateDisposable {
            disposable.dispose()
        }
        
        if let questState = questState, let key = questState.key {
            questStateDisposable = CompositeDisposable()
            startQuestButton.isHidden = true
            questTitleView.isHidden = false
            questStateDisposable?.add(inventoryRepository.getQuest(key: key).on(value: {[weak self] quest in
                self?.questTitleContentView.titleLabel.text = quest?.text
                self?.questTitleContentView.setNeedsLayout()
                if let quest = quest, questState.active {
                    self?.partyQuestView.configure(state: questState, quest: quest)
                    self?.partyQuestView.isHidden = false
                    self?.questContentStackView.setBorders()
                } else {
                    self?.partyQuestView.isHidden = true
                }
            }).start())
            questTitleContentView.imageView.setImagewith(name: "inventory_quest_scroll_\(questState.key ?? "")")
            
            partyQuestView.alpha = 1.0
            questTitleContentView.imageView.alpha = 1.0
            if questState.active {
                questTitleSeparator.isHidden = false
                questInvitationUserView.isHidden = true
                if questState.members.contains(where: { participant -> Bool in
                    return participant.userID == inventoryRepository.currentUserId && participant.accepted
                }) {
                    let count = questState.members.filter({ (participant) -> Bool in
                        return participant.accepted
                    }).count
                    if count == 1 {
                        questTitleContentView.detailLabel.text = L10n.Party.questParticipantOne
                    } else {
                        questTitleContentView.detailLabel.text = L10n.Party.questParticipantCount(count)
                    }
                } else {
                    questTitleContentView.detailLabel.text = L10n.Party.questNotParticipating
                    partyQuestView.alpha = 0.5
                    questTitleContentView.imageView.alpha = 0.5
                }
            } else {
                questTitleSeparator.isHidden = true
                let numberResponded = questState.members.filter { (participant) -> Bool in
                    return participant.responded
                }.count
                questTitleContentView.detailLabel.text = L10n.Party.questNumberResponded(numberResponded, questState.members.count)
                
                if let leaderID = questState.leaderID, leaderID != (userRepository.currentUserId ?? "") {
                    questStateDisposable?.add(socialRepository.getMember(userID: leaderID, retrieveIfNotFound: true).skipNil().on(value: {[weak self] (questLeader) in
                        self?.questInvitationUserView.isHidden = false
                        self?.questContentStackView.setBorders()
                        self?.questInvitationuserLabel.text = L10n.Party.invitedToQuest(questLeader.profile?.name ?? "")
                        self?.questInvitationUserAvatarView.avatar = AvatarViewModel(avatar: questLeader)
                    }).start())
                } else {
                    questInvitationUserView.isHidden = true
                }
            }
            questMechanicsButton.isHidden = false
            questTitleContentView.setNeedsLayout()
        } else {
            startQuestButton.isHidden = false
            questTitleView.isHidden = true
            questTitleSeparator.isHidden = true
            partyQuestView.isHidden = true
            questInvitationUserView.isHidden = true
            questMechanicsButton.isHidden = true
        }
        questContentStackView.setBorders()
    }
    
    private func update(user: UserProtocol) {
        questInvitationButtons.isHidden = !(user.party?.quest?.rsvpNeeded ?? false)
        if let pendingDamage = user.party?.quest?.progress?.up, pendingDamage > 0 {
            partyQuestView.setPendingDamage(pendingDamage)
        }
        if let collectedItems = user.party?.quest?.progress?.collectedItems, collectedItems > 0 {
            partyQuestView.setCollectedItems(collectedItems)
        }
        if questStateDisposable == nil {
            updateQuestStateInfo(questState: user.party?.quest)
        }
        
        let partyInvitations = user.invitations.filter { (invitation) -> Bool in
            return invitation.isPartyInvitation
        }
        if partyInvitations.isEmpty {
            invitationsListView.isHidden = true
            mainStackviewOffset.constant = 16
        } else {
            invitationsListView.isHidden = false
            mainStackviewOffset.constant = 0
        }
        invitationsListView.set(invitations: partyInvitations)
    }
    
    @IBAction func rejectQuestInvitation(_ sender: Any) {
        if let groupID = groupProperty.value?.id {
            disposable.inner.add(socialRepository.rejectQuestInvitation(groupID: groupID).observeCompleted {})
        }
    }
    
    @IBAction func acceptQuestInvitation(_ sender: Any) {
        if let groupID = groupProperty.value?.id {
            disposable.inner.add(socialRepository.acceptQuestInvitation(groupID: groupID).observeCompleted {})
        }
    }
    
    @objc
    private func openQuestDetailView() {
        perform(segue: StoryboardSegue.Social.questDetailSegue)
    }
    
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == StoryboardSegue.Social.questDetailSegue.rawValue {
            if let destination = segue.destination as? QuestDetailViewController {
                destination.groupID = groupProperty.value?.id
                destination.questKey = groupProperty.value?.quest?.key
            }
        } else if segue.identifier == StoryboardSegue.Social.userProfileSegue.rawValue {
            if let destination = segue.destination as? UserProfileViewController {
                destination.userID = selectedMember?.id
                destination.username = selectedMember?.username
            }
        }
        super.prepare(for: segue, sender: sender)
    }
    
    @IBAction func startQuestButtonTapped(_ sender: Any) {
        let itemNavigationController = StoryboardScene.Main.itemNavigationController.instantiate()
        let itemViewController = itemNavigationController.topViewController as? ItemsViewController
        itemViewController?.itemType = "quests"
        present(itemNavigationController, animated: true, completion: nil)
    }
    
    private func showTransferOwnershipDialog(memberID: String, displayName: String) {
        let alert = HabiticaAlertController(title: L10n.Party.transferOwnershipTitle, message: L10n.Party.transferOwnershipDescription(displayName))
        alert.addAction(title: L10n.transfer, style: .default, isMainAction: true) {[weak self] _ in
            self?.socialRepository.transferOwnership(groupID: self?.groupID ?? "", userID: memberID)
                .on(completed: {
                    ToastManager.show(text: L10n.Groups.transferredTo(displayName), color: .green)
                })
                .start()
        }
        alert.addCancelAction()
        alert.show()
    }
    
    @IBAction func openInviteView(_ sender: Any) {
        if isLeader {
            parent?.perform(segue: StoryboardSegue.Social.findMembersSegue)
        } else {
            parent?.perform(segue: StoryboardSegue.Social.inviteMembersSegue)
        }
    }
    
    private func showRemoveMemberDialog(memberID: String, displayName: String) {
        let alert = HabiticaAlertController(title: L10n.Party.removeMemberTitle(displayName))
        alert.addAction(title: L10n.remove, style: .destructive, isMainAction: true) {[weak self] _ in
            self?.socialRepository.removeMember(groupID: self?.groupID ?? "", userID: memberID)
                .flatMap(.latest, { _ in
                    return self?.socialRepository.retrieveGroupMembers(groupID: self?.groupID ?? "") ?? Signal.empty
                })
                .observeCompleted {
                    ToastManager.show(text: L10n.Groups.removed(displayName), color: .red)
                }
        }
        alert.addCancelAction()
        alert.show()
    }
    
    @IBAction func showQuestMechanicsSheet(_ sender: Any) {
        let sheet = HostingBottomSheetController(rootView: BottomSheetView(content: VStack {
            VStack(alignment: .leading) {
                Text(L10n.questMechanics)
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .center)
                Text(L10n.questMechanicsBossTitle)
                    .foregroundStyle(Color(ThemeService.shared.theme.primaryTextColor))
                    .font(.system(size: 16))
                Text(L10n.questMechanicsBossDescription)
                    .font(.system(size: 12))
                    .padding(.bottom, 12)
                Text(L10n.questMechanicsCollectingTitle)
                    .foregroundStyle(Color(ThemeService.shared.theme.primaryTextColor))
                    .font(.system(size: 16))
                Text(L10n.questMechanicsCollectingDescription)
                    .font(.system(size: 12))
                    .padding(.bottom, 12)
                Text(L10n.questMechanicsDamageTitle)
                    .foregroundStyle(Color(ThemeService.shared.theme.primaryTextColor))
                    .font(.system(size: 16))
                Text(L10n.questMechanicsDamageDescription)
                    .font(.system(size: 12))
                    .padding(.bottom, 12)
                Text(L10n.questMechanicsPausingTitle)
                    .foregroundStyle(Color(ThemeService.shared.theme.primaryTextColor))
                    .font(.system(size: 16))
                Text(L10n.questMechanicsPausingDescription)
                    .font(.system(size: 12))
                    .padding(.bottom, 12)
                Text(L10n.questMechanicsRageTitle)
                    .foregroundStyle(Color(ThemeService.shared.theme.primaryTextColor))
                    .font(.system(size: 16))
                Text(L10n.questMechanicsRageDescription)
                    .font(.system(size: 12))
                Spacer()
            }
            .foregroundStyle(Color(ThemeService.shared.theme.ternaryTextColor))
            .padding(.horizontal, 30)
            .padding(.vertical, 16)
        }))
        sheet.show()
    }
}

struct PartyChallengeList: View {
    let challenges: [ChallengeProtocol]
    let onTap: (ChallengeProtocol) -> Void
    @ObservedObject var themeService = ThemeService.shared

    var body: some View {
        VStack(spacing: 8) {
            if challenges.isEmpty {
                Text(L10n.Party.noChallenges)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(themeService.theme.ternaryTextColor))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(16)
            }
            ForEach(realm: challenges, id: \.id) { challenge in
                Button {
                    onTap(challenge)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(challenge.name ?? "").font(.headline).multilineTextAlignment(.leading)
                            Text("\(challenge.memberCount) \(L10n.participants)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if challenge.prize > 0 {
                            HStack(spacing: 4) {
                                Image(uiImage: HabiticaIcons.imageOfGem)
                                Text("\(challenge.prize)").font(.headline).foregroundStyle(Color(UIColor.green10))
                            }
                        }
                    }
                    .foregroundStyle(Color(themeService.theme.primaryTextColor))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(themeService.theme.windowBackgroundColor))
                    .cornerRadius(UIConstants.largeCornerRadius)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
