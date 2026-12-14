# Encryption (#38): one storage file's IsEncrypted can't be read (vm-db-01's full). Its restore
# point reads empty, and so do the rollups of every backup that covers that file. Applied on top
# of tests/mock/data.
$encStorageId = 'e1' + $ids.PointDbFull.Substring(2)
$global:MockVbr.Storages[$encStorageId].PSObject.Properties.Remove('IsEncrypted')
$global:MockVbr.Storages[$encStorageId] | Add-Member -MemberType ScriptProperty -Name 'IsEncrypted' -Value { throw 'Mock: encryption flag unreadable.' }
