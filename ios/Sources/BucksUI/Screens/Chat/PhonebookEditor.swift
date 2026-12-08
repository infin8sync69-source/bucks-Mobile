import SwiftUI
import BucksCore
#if os(iOS)
import Contacts
import ContactsUI
#endif

/// What the phonebook editor opens on: a new contact, or one already in the phone's address book.
enum PhonebookEdit: Identifiable {
    case new
    case existing(String)
    var id: String { switch self { case .new: "new"; case .existing(let id): id } }
}

/// The phone's own contact card (ContactsUI), so the Contacts screen can add, edit and delete phonebook entries. Changes are saved
/// in the phone's address book by iOS; nothing goes to Bucks. Off iOS (the Mac preview harness) there is no address book.
struct PhonebookEditor: View {
    let edit: PhonebookEdit
    let onDone: () -> Void
    var body: some View {
        #if os(iOS)
        PhonebookEditorController(edit: edit, onDone: onDone).ignoresSafeArea()
        #else
        VStack(spacing: 12) {
            Muted("The phonebook can only be edited on an iPhone.")
            Button("Close", action: onDone)
        }.padding(40)
        #endif
    }
}

#if os(iOS)
private struct PhonebookEditorController: UIViewControllerRepresentable {
    let edit: PhonebookEdit
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let vc: CNContactViewController
        switch edit {
        case .new:
            vc = CNContactViewController(forNewContact: nil)
        case .existing(let id):
            let keys = [CNContactViewController.descriptorForRequiredKeys()]
            if let c = try? CNContactStore().unifiedContact(withIdentifier: id, keysToFetch: keys) {
                vc = CNContactViewController(for: c)
                vc.allowsEditing = true
                vc.allowsActions = true
                vc.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in context.coordinator.onDone() })
            } else {
                // Gone from the phonebook since the list was read: offer a new card rather than an empty screen.
                vc = CNContactViewController(forNewContact: nil)
            }
        }
        vc.contactStore = CNContactStore()
        vc.delegate = context.coordinator
        return UINavigationController(rootViewController: vc)
    }

    func updateUIViewController(_ vc: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, CNContactViewControllerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        /// Saved, cancelled or deleted.
        func contactViewController(_ viewController: CNContactViewController, didCompleteWith contact: CNContact?) { onDone() }
    }
}
#endif
