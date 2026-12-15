# Download a file or folder from a private Azure Windows VM

Run [Receive-AzVMFile](Receive-AzVMFile.ps1) from the repository root in PowerShell 7. Keep [the Windows helper](Private/Send-VMFile.ps1) in the adjacent `Private` folder. The helper runs through Azure Managed Run Command. You do not need an inbound connection to the VM, a public IP on the VM or a VM password.

## Before you start

- Sign in to Azure CLI with `az login`. Use a running Windows VM with a ready Azure VM agent and Windows PowerShell 5.1. You need VM read access and permission to read, write and delete [Managed Run Commands](https://learn.microsoft.com/en-us/azure/virtual-machines/windows/run-command-managed). The helper runs as SYSTEM. Only request data you are authorised to handle.
- For downloads, choose a dedicated private container in an approved Azure public cloud storage account. Both machines need HTTPS access to its normal Blob endpoint. For [private endpoints](https://learn.microsoft.com/en-us/azure/storage/common/storage-private-endpoints), check the routes and DNS from both machines. No storage account or network rules are created by this script.
- Your signed-in identity needs permission to read container properties, create, read and delete blobs and issue a [user delegation SAS](https://learn.microsoft.com/en-us/azure/storage/blobs/storage-blob-user-delegation-sas-create-cli). One option is Storage Blob Data Contributor on the transfer container plus [Storage Blob Delegator](https://learn.microsoft.com/en-us/rest/api/storageservices/create-user-delegation-sas) on the account. Subscription administration alone may not give data access.
- Choose an existing local folder outside Git with access restricted to you. Application folders may contain secrets. Check sync settings and storage retention before moving production data.

## Download a known path

Replace the example values. Run the preview first. `-WhatIf` validates the inputs locally and makes no Azure requests.

```powershell
$vm = @{
    Subscription  = 'Example subscription'
    ResourceGroup = 'example-group'
    VMName        = 'win01'
}
$transfer = @{
    StorageAccount = 'examplestorage'
    Container      = 'vm-file-transfers'
    Destination    = "$HOME/PrivateTransfers"
}
$source = 'C:\Program Files\Example Software'
./Azure/Receive-AzVMFile.ps1 @vm @transfer -Path $source -WhatIf
```

Choose one of the following commands in the same PowerShell session.

```powershell
# A folder produces Example Software.zip with the top-level folder intact
$result = ./Azure/Receive-AzVMFile.ps1 @vm @transfer -Path $source
$result

# A single file keeps its original name and contents
./Azure/Receive-AzVMFile.ps1 @vm @transfer -Path "$source\bin\Example.dll"
```

## Find one file

Start with the narrowest likely folder. `-Depth 0` checks just that folder. Omit `-Depth` to include all levels. The search applies a [filename filter during enumeration](https://learn.microsoft.com/en-us/dotnet/api/system.io.directoryinfo.enumeratefiles) on the VM and checks the long filename exactly, ignoring case. It reads no file contents during the search. No index or extra software is required.

```powershell
# List matching paths without storage access or a download
./Azure/Receive-AzVMFile.ps1 @vm -SearchRoot $source -FindFile 'Example.dll' -Depth 4 -ListOnly

# Download only if exactly one file matches within this scope
./Azure/Receive-AzVMFile.ps1 @vm @transfer -SearchRoot $source -FindFile 'Example.dll' -Depth 4
```

If there are several matches, choose one with `-Path`. The search stops after the sixth match and returns up to five paths within the Run Command output limit. Inaccessible folders fail the search. A search never follows junctions or symbolic links. A folder archive includes hidden files and empty directories, skips reparse points and reports the number skipped.

## What happens to the data

1. The client gives the VM a protected, HTTPS-only grant to create one randomly named blob. The grant expires after 45 minutes. The VM receives no account key. A list-only request uses no grant.
2. The VM reads a file directly or builds a ZIP in temporary storage. Allow room for the whole archive. Locked files, long paths or insufficient space can fail the transfer. The ZIP closes and is removed on completion or error. The single [Put Blob](https://learn.microsoft.com/en-us/rest/api/storageservices/put-blob) upload is limited to 5,000 MiB. The script allows 30 minutes for upload and 40 minutes for guest execution.
3. Azure CLI downloads to a temporary local file using your sign-in. The script checks the length and SHA-256 before renaming the file. Existing files are preserved. Check the returned path and any warnings.
4. The client attempts to delete its Run Command and temporary blob even on failure. After deleting the blob it checks that the active copy is gone. Check cleanup warnings, particularly after timeouts or interruptions. Remove only the indicated transfer artefacts. [Soft delete](https://learn.microsoft.com/en-us/azure/storage/blobs/soft-delete-blob-overview) or [versioning](https://learn.microsoft.com/en-us/azure/storage/blobs/versioning-overview) can retain data after deletion. The script leaves the container in place.

For sensitive transfers, use a dedicated container and agree its retention settings first. A [lifecycle rule](https://learn.microsoft.com/en-us/azure/storage/blobs/lifecycle-management-policy-delete) limited to the container prefix can remove abandoned block blobs if a client is interrupted. Rules run asynchronously. Expiry of the upload grant alone does not delete data. Disk encryption protects the local copy at rest. The ZIP itself has no password. Delete it and any extracted files when the comparison is finished, and account for backups or snapshots.

The archive is for comparing file contents. A live directory may change while being read. Windows permissions and alternate data streams are outside the scope of this copy.
