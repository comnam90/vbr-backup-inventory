// Fake Veeam SDK classes for tests/Test-Collector.ps1: only the static members the collector
// calls. Instance objects (jobs, backups, points, storages) are PowerShell objects built by
// tests/mock/data; these classes only hand them back from MockVbr.Store, which the mock data
// fills. A type can't be redefined in a session, so each scenario runs in a fresh process.
//
// Must compile with Windows PowerShell 5.1's C# 5 compiler: no string interpolation, no
// expression-bodied members, no auto-property initializers, no out variables.
using System;
using System.Collections.Generic;

namespace MockVbr
{
    // Base for mock objects the collector may count on its own: on Windows PowerShell 5.1 a
    // lone [pscustomobject] has no .Count (it reads $null), but a real VBR object, like any
    // other .NET object, reads 1. New-MockObject adds note properties onto one of these.
    public class MockObject
    {
    }

    // Backup stats whose sizes can't be read: each getter throws, as a real SDK property can.
    public class ThrowingStats
    {
        public long BackupSize { get { throw new InvalidOperationException("Mock stats unavailable."); } }
        public long DataSize { get { throw new InvalidOperationException("Mock stats unavailable."); } }
    }

    public static class Store
    {
        // Returned by CBackupJob.GetAll(), in this order.
        public static List<object> Jobs = new List<object>();
        // Lowercase job Id -> job, for CBackupJob.Get(Guid). Holds jobs GetAll() doesn't return too.
        public static Dictionary<string, object> JobById = new Dictionary<string, object>();
        // Lowercase job Ids for which CBackupJob.Get(Guid) throws, as an unreadable SDK call.
        public static HashSet<string> JobGetThrows = new HashSet<string>();
        // Lowercase repository Id -> repository, for CBackupRepository.Get(Guid): repositories no
        // cmdlet lists (a Veeam Data Cloud Vault Archive repository, 13.2.0.193).
        public static Dictionary<string, object> RepoById = new Dictionary<string, object>();
        // Lowercase repository Id -> bytes, for CBackupRepository.GetRepositoryBackupsSize(Guid).
        public static Dictionary<string, long> BackupsSizeById = new Dictionary<string, long>();
        // "<original storage id>|<capacity extent id>" (lowercase) -> shadow storage.
        public static Dictionary<string, object> ShadowStorages = new Dictionary<string, object>();
        // Returned by CExternalRepository.GetAll(), in this order.
        public static List<object> ExternalRepos = new List<object>();
        // Lowercase Id -> external repository, for CExternalRepository.Get/Find(Guid). Holds ones
        // GetAll() doesn't return too.
        public static Dictionary<string, object> ExternalRepoById = new Dictionary<string, object>();
        // CExternalRepository.GetAll() throws (scenario).
        public static bool ExternalReposGetAllThrows = false;
        // Lowercase NAS point Id -> CNasBackup, for CNasBackup.GetByNasPointId(Guid) (#46).
        public static Dictionary<string, object> NasBackupByPointId = new Dictionary<string, object>();
        // Lowercase NAS point Ids for which CNasBackup.GetByNasPointId(Guid) throws, as vHC saw
        // for a share whose repository is gone ("Unable to find repository id").
        public static HashSet<string> NasBackupThrows = new HashSet<string>();
        // Lowercase NAS point Id -> CNasBackupPoint, for CNasBackupPoint.Get(Guid) (#46).
        public static Dictionary<string, object> NasPointById = new Dictionary<string, object>();
        // Static calls made, "Type::Method", for assertions.
        public static List<string> Calls = new List<string>();

        public static string ShadowKey(Guid storageId, Guid extentId)
        {
            return (storageId.ToString() + "|" + extentId.ToString()).ToLowerInvariant();
        }
    }
}

namespace Veeam.Backup.Core
{
    public class CBackupJob
    {
        public static object[] GetAll()
        {
            MockVbr.Store.Calls.Add("CBackupJob::GetAll");
            return MockVbr.Store.Jobs.ToArray();
        }

        // Returns null when no job has this Id, like the SDK does for a deleted job.
        public static object Get(Guid id)
        {
            MockVbr.Store.Calls.Add("CBackupJob::Get");
            if (MockVbr.Store.JobGetThrows.Contains(id.ToString().ToLowerInvariant())) { throw new InvalidOperationException("mock: job could not be read " + id.ToString()); }
            object job;
            return MockVbr.Store.JobById.TryGetValue(id.ToString().ToLowerInvariant(), out job) ? job : null;
        }
    }

    public class CBackupRepository
    {
        // Returns null when no repository has this Id.
        public static object Get(Guid id)
        {
            MockVbr.Store.Calls.Add("CBackupRepository::Get");
            object repo;
            return MockVbr.Store.RepoById.TryGetValue(id.ToString().ToLowerInvariant(), out repo) ? repo : null;
        }

        // The console's Used Space (13.2.0.193). Throws for an Id with no entry, as an unreadable source.
        public static long GetRepositoryBackupsSize(Guid id)
        {
            MockVbr.Store.Calls.Add("CBackupRepository::GetRepositoryBackupsSize");
            long size;
            if (MockVbr.Store.BackupsSizeById.TryGetValue(id.ToString().ToLowerInvariant(), out size)) { return size; }
            throw new InvalidOperationException("mock: no backups size for " + id.ToString());
        }
    }

    // NAS backups (#46), read as vHC reads them. Synthetic: no lab has confirmed the shape yet.
    public class CNasBackup
    {
        public static object GetByNasPointId(Guid pointId)
        {
            MockVbr.Store.Calls.Add("CNasBackup::GetByNasPointId");
            string key = pointId.ToString().ToLowerInvariant();
            if (MockVbr.Store.NasBackupThrows.Contains(key)) { throw new InvalidOperationException("mock: Unable to find repository id for point " + key); }
            object backup;
            return MockVbr.Store.NasBackupByPointId.TryGetValue(key, out backup) ? backup : null;
        }
    }

    public class CNasBackupPoint
    {
        public static object Get(Guid pointId)
        {
            MockVbr.Store.Calls.Add("CNasBackupPoint::Get");
            object point;
            return MockVbr.Store.NasPointById.TryGetValue(pointId.ToString().ToLowerInvariant(), out point) ? point : null;
        }
    }

    public class CStorage
    {
        public static object FindShadowStorageByOriginalStorageId(Guid storageId, Guid capacityExtentId)
        {
            MockVbr.Store.Calls.Add("CStorage::FindShadowStorageByOriginalStorageId");
            object shadow;
            return MockVbr.Store.ShadowStorages.TryGetValue(MockVbr.Store.ShadowKey(storageId, capacityExtentId), out shadow) ? shadow : null;
        }
    }
}

namespace Veeam.Backup.ExternalRepository
{
    // External repositories (a Veeam Data Cloud Vault on Azure, 13.1.2.57): listed here where
    // Get-VBRExternalRepository throws.
    public class CExternalRepository
    {
        public static object[] GetAll()
        {
            MockVbr.Store.Calls.Add("CExternalRepository::GetAll");
            if (MockVbr.Store.ExternalReposGetAllThrows) { throw new InvalidOperationException("mock: external repositories could not be listed"); }
            return MockVbr.Store.ExternalRepos.ToArray();
        }

        // Returns null when no external repository has this Id.
        public static object Get(Guid id)
        {
            MockVbr.Store.Calls.Add("CExternalRepository::Get");
            return Lookup(id);
        }

        public static object Find(Guid id)
        {
            MockVbr.Store.Calls.Add("CExternalRepository::Find");
            return Lookup(id);
        }

        private static object Lookup(Guid id)
        {
            object repo;
            return MockVbr.Store.ExternalRepoById.TryGetValue(id.ToString().ToLowerInvariant(), out repo) ? repo : null;
        }
    }
}
