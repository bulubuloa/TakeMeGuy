import SwiftUI

// MARK: - File Transfer View
struct FileTransferView: View {
    @StateObject private var fileTransferService = iOSFileTransferService()

    @State private var showingLocalFiles = false
    @State private var selectedFiles: Set<String> = []
    @State private var isSelectionMode = false

    var body: some View {
        VStack(spacing: 0) {
            // Tab selector
            Picker("", selection: $showingLocalFiles) {
                Text("Remote").tag(false)
                Text("Local").tag(true)
            }
            .pickerStyle(.segmented)
            .padding()

            if showingLocalFiles {
                localFilesView
            } else {
                remoteFilesView
            }

            // Active transfers
            if !fileTransferService.activeTransfers.isEmpty {
                transfersView
            }
        }
        .navigationTitle("Files")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if !showingLocalFiles {
                    Menu {
                        Button(action: { fileTransferService.navigateToHome() }) {
                            Label("Home", systemImage: "house")
                        }
                        Button(action: { fileTransferService.navigateUp() }) {
                            Label("Go Up", systemImage: "arrow.up")
                        }
                        Button(action: { toggleSelectionMode() }) {
                            Label(isSelectionMode ? "Cancel" : "Select", systemImage: isSelectionMode ? "xmark" : "checkmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .onAppear {
            fileTransferService.requestFileList(at: "~")
        }
    }

    // MARK: - Remote Files View
    private var remoteFilesView: some View {
        Group {
            if fileTransferService.isLoading {
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if fileTransferService.files.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "folder")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)
                    Text("Empty Folder")
                        .font(.headline)
                    Text("This folder is empty")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: isSelectionMode ? $selectedFiles : .constant(Set())) {
                    // Current path
                    Section {
                        HStack {
                            Image(systemName: "folder")
                                .foregroundColor(.secondary)
                            Text(fileTransferService.currentPath)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    // Files
                    Section {
                        ForEach(fileTransferService.files) { file in
                            FileRow(file: file)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    handleFileTap(file)
                                }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    // MARK: - Local Files View
    private var localFilesView: some View {
        Group {
            let localFiles = fileTransferService.getLocalFiles()

            if localFiles.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)
                    Text("No Downloads")
                        .font(.headline)
                    Text("Downloaded files will appear here")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(localFiles) { file in
                        LocalFileRow(file: file)
                    }
                    .onDelete(perform: deleteLocalFiles)
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    // MARK: - Transfers View
    private var transfersView: some View {
        VStack(spacing: 0) {
            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(fileTransferService.activeTransfers.values), id: \.id) { transfer in
                        TransferProgressView(transfer: transfer) {
                            fileTransferService.cancelTransfer(transfer.id)
                        }
                    }
                }
                .padding()
            }
            .frame(height: 80)
            .background(Color(uiColor: .secondarySystemBackground))
        }
    }

    // MARK: - Actions
    private func handleFileTap(_ file: FileInfo) {
        if isSelectionMode {
            if selectedFiles.contains(file.id) {
                selectedFiles.remove(file.id)
            } else {
                selectedFiles.insert(file.id)
            }
        } else if file.isDirectory {
            fileTransferService.navigateTo(file.path)
        } else {
            // Download file
            fileTransferService.downloadFile(file)
        }
    }

    private func toggleSelectionMode() {
        isSelectionMode.toggle()
        if !isSelectionMode {
            selectedFiles.removeAll()
        }
    }

    private func deleteLocalFiles(at offsets: IndexSet) {
        let localFiles = fileTransferService.getLocalFiles()
        for index in offsets {
            let file = localFiles[index]
            try? fileTransferService.deleteLocalFile(at: file.path)
        }
    }
}

// MARK: - File Row
struct FileRow: View {
    let file: FileInfo

    var body: some View {
        HStack(spacing: 12) {
            // Icon
            Image(systemName: file.fileType.icon)
                .font(.title2)
                .foregroundColor(iconColor)
                .frame(width: 32)

            // Info
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.body)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    if !file.isDirectory {
                        Text(file.size.humanReadableSize)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if let date = file.modificationDate {
                        Text(date, style: .date)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Spacer()

            // Disclosure indicator for directories
            if file.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var iconColor: Color {
        switch file.fileType {
        case .directory: return .blue
        case .image: return .purple
        case .video: return .pink
        case .audio: return .orange
        case .document, .text, .pdf: return .red
        case .code: return .green
        case .archive: return .brown
        default: return .gray
        }
    }
}

// MARK: - Local File Row
struct LocalFileRow: View {
    let file: LocalFileInfo

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: file.isDirectory ? "folder.fill" : "doc.fill")
                .font(.title2)
                .foregroundColor(.accentColor)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.body)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(file.formattedSize)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let date = file.modificationDate {
                        Text(date, style: .relative)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Spacer()

            // Share button
            ShareLink(item: URL(fileURLWithPath: file.path)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.body)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Transfer Progress View
struct TransferProgressView: View {
    let transfer: TransferProgress
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: transfer.direction == .download ? "arrow.down.circle" : "arrow.up.circle")
                    .foregroundColor(.accentColor)

                Text(transfer.fileName)
                    .font(.caption)
                    .lineLimit(1)

                Spacer()

                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            ProgressView(value: transfer.progress)

            HStack {
                Text("\(Int(transfer.progress * 100))%")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Spacer()

                Text(transfer.totalBytes.humanReadableSize)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .frame(width: 200)
        .background(Color(uiColor: .tertiarySystemBackground))
        .cornerRadius(12)
    }
}

#Preview {
    NavigationStack {
        FileTransferView()
    }
}
