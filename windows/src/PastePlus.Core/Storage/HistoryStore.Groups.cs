using PastePlus.Core.Models;
using PastePlus.Core.Settings;

namespace PastePlus.Core.Storage;

public sealed partial class HistoryStore
{
    private const string RecordColumnsQualified =
        "r.id, r.kind, r.preview, r.text, r.url_string, r.image_path, r.source_name, r.source_bundle, " +
        "r.content_hash, r.created_at, r.last_used_at, r.favorited_at, r.ocr_text, r.ocr_indexed_at, r.has_rich_text, " +
        "r.source_device_id, r.source_device_name";

    /// <summary>全部收藏夹的摘要，按最近更新倒序。</summary>
    public IReadOnlyList<ClipboardGroupSummary> FetchGroups()
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            var rows = new List<(ClipboardGroup Group, int Count)>();
            using (var command = Command(
                "SELECT g.id, g.name, g.color_index, g.created_at, g.updated_at, COUNT(m.record_id) " +
                "FROM clipboard_groups g " +
                "LEFT JOIN clipboard_group_members m ON m.group_id = g.id " +
                "GROUP BY g.id, g.name, g.color_index, g.created_at, g.updated_at " +
                "ORDER BY g.updated_at DESC, g.id DESC"))
            using (var reader = command.ExecuteReader())
            {
                while (reader.Read())
                {
                    var group = new ClipboardGroup
                    {
                        Id = Guid.Parse(reader.GetString(0)),
                        Name = reader.GetString(1),
                        ColorIndex = reader.GetInt32(2),
                        CreatedAt = UnixTime.FromSeconds(reader.GetDouble(3)),
                        UpdatedAt = UnixTime.FromSeconds(reader.GetDouble(4)),
                    };
                    rows.Add((group, reader.GetInt32(5)));
                }
            }

            var previewsByGroup = new Dictionary<Guid, List<ClipboardRecord>>();
            if (rows.Count > 0)
            {
                using var previewCommand = Command(
                    $"SELECT group_id, {RecordColumns} FROM (" +
                    $"SELECT m.group_id, {RecordColumnsQualified}, " +
                    "ROW_NUMBER() OVER (PARTITION BY m.group_id ORDER BY m.added_at DESC, r.id DESC) AS rn " +
                    "FROM clipboard_group_members m " +
                    "JOIN clipboard_records r ON r.id = m.record_id" +
                    ") WHERE rn <= $limit ORDER BY group_id, rn ASC",
                    ("$limit", ClipboardGroupSummary.PreviewLimit));
                using var reader = previewCommand.ExecuteReader();
                while (reader.Read())
                {
                    var groupId = Guid.Parse(reader.GetString(0));
                    if (!previewsByGroup.TryGetValue(groupId, out var list)) previewsByGroup[groupId] = list = [];
                    list.Add(ReadRecord(reader, offset: 1));
                }
            }

            return rows.Select(row => new ClipboardGroupSummary
            {
                Group = row.Group,
                MemberCount = row.Count,
                PreviewRecords = previewsByGroup.TryGetValue(row.Group.Id, out var previews) ? previews : [],
            }).ToList();
        }
    }

    public bool GroupExists(Guid id)
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            return Scalar<long>("SELECT EXISTS(SELECT 1 FROM clipboard_groups WHERE id = $id)", ("$id", Key(id))) != 0;
        }
    }

    /// <summary>收藏夹里的记录，按加入时间倒序。</summary>
    public IReadOnlyList<ClipboardRecord> FetchGroupMembers(Guid groupId, int limit = 200)
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            return ReadGroupMembers(groupId, limit);
        }
    }

    /// <summary>导出收藏夹时读取全部成员（不受面板展示上限截断），按加入时间倒序。</summary>
    public IReadOnlyList<ClipboardRecord> ListGroupRecordsForExport(Guid groupId)
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            return ReadRecords(
                $"SELECT {RecordColumnsQualified} FROM clipboard_group_members m " +
                "JOIN clipboard_records r ON r.id = m.record_id " +
                "WHERE m.group_id = $gid ORDER BY m.added_at DESC, r.id DESC",
                [("$gid", Key(groupId))]);
        }
    }

    /// <summary>每条记录属于哪些收藏夹，按创建先后排列。成员卡片顶部的色带据此上色。</summary>
    public Dictionary<Guid, List<Guid>> FetchGroupMembershipIndex()
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            var index = new Dictionary<Guid, List<Guid>>();
            using var command = Command(
                "SELECT m.record_id, m.group_id FROM clipboard_group_members m " +
                "JOIN clipboard_groups g ON g.id = m.group_id ORDER BY g.created_at ASC, g.id ASC");
            using var reader = command.ExecuteReader();
            while (reader.Read())
            {
                if (!Guid.TryParse(reader.GetString(0), out var recordId) || !Guid.TryParse(reader.GetString(1), out var groupId))
                    continue;
                if (!index.TryGetValue(recordId, out var list)) index[recordId] = list = [];
                list.Add(groupId);
            }
            return index;
        }
    }

    /// <summary>新建收藏夹并放入第一批记录。已不存在的记录会被跳过。</summary>
    public void CreateGroup(ClipboardGroup group, IReadOnlyList<Guid> recordIds)
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            InTransaction(() =>
            {
                Execute(
                    "INSERT INTO clipboard_groups(id, name, color_index, created_at, updated_at) VALUES($id, $name, $color, $created, $updated)",
                    ("$id", Key(group.Id)),
                    ("$name", group.Name),
                    ("$color", ClipboardGroupPalette.Normalize(group.ColorIndex)),
                    ("$created", UnixTime.ToSeconds(group.CreatedAt)),
                    ("$updated", UnixTime.ToSeconds(group.UpdatedAt)));
                InsertMembership(recordIds, group.Id, group.CreatedAt);
                RecordChange();
            });
            AfterWrite(null);
        }
    }

    /// <summary>改名、改色。名称为空时保留原名。</summary>
    public void UpdateGroup(Guid id, string? name, int? colorIndex, DateTimeOffset? at = null)
    {
        var date = at ?? _clock.GetUtcNow();
        lock (_gate)
        {
            ThrowIfDisposed();
            InTransaction(() =>
            {
                var key = Key(id);
                if (name is not null)
                {
                    var trimmed = name.Trim();
                    if (trimmed.Length > 0) Execute("UPDATE clipboard_groups SET name = $name WHERE id = $id", ("$name", trimmed), ("$id", key));
                }
                if (colorIndex is { } color)
                {
                    Execute("UPDATE clipboard_groups SET color_index = $color WHERE id = $id",
                        ("$color", ClipboardGroupPalette.Normalize(color)), ("$id", key));
                }
                TouchGroup(id, date);
                RecordChange();
            });
            AfterWrite(null);
        }
    }

    /// <summary>删除收藏夹和成员关系，记录留在历史里且仍是收藏。</summary>
    public void DeleteGroup(Guid id)
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            InTransaction(() =>
            {
                Execute("DELETE FROM clipboard_groups WHERE id = $id", ("$id", Key(id)));
                RecordChange();
            });
            AfterWrite(null);
        }
    }

    /// <summary>把一批记录放进或移出收藏夹。放进去时收藏夹移到最新位置。</summary>
    public void SetGroupMembership(IReadOnlyList<Guid> recordIds, Guid groupId, bool isMember, DateTimeOffset? at = null)
    {
        if (recordIds.Count == 0) return;
        var date = at ?? _clock.GetUtcNow();
        lock (_gate)
        {
            ThrowIfDisposed();
            InTransaction(() =>
            {
                var groupKey = Key(groupId);
                if (Scalar<long>("SELECT COUNT(*) FROM clipboard_groups WHERE id = $id", ("$id", groupKey)) == 0)
                {
                    throw new InvalidOperationException(L("收藏夹已被删除", "Folder has been deleted"));
                }
                if (isMember)
                {
                    InsertMembership(recordIds, groupId, date);
                }
                else
                {
                    foreach (var recordId in recordIds)
                    {
                        Execute("DELETE FROM clipboard_group_members WHERE group_id = $gid AND record_id = $rid",
                            ("$gid", groupKey), ("$rid", Key(recordId)));
                    }
                }
                RecordChange();
            });
            AfterWrite(null);
        }
    }

    /// <summary>批量收藏或取消收藏；取消收藏时一并移出所有收藏夹，并按需要同时在单事务内执行预算清理。</summary>
    public void SetFavoriteBatch(IReadOnlyList<Guid> recordIds, DateTimeOffset? at, ClipboardHistoryLimits? limits = null)
    {
        if (recordIds.Count == 0) return;
        var seconds = at is null ? (object?)null : UnixTime.ToSeconds(at.Value);
        lock (_gate)
        {
            ThrowIfDisposed();
            var plan = InTransaction(() =>
            {
                var changed = false;
                foreach (var id in recordIds)
                {
                    var key = Key(id);
                    using var update = Command("UPDATE clipboard_records SET favorited_at = $at WHERE id = $id", ("$at", seconds), ("$id", key));
                    if (update.ExecuteNonQuery() > 0) changed = true;
                    if (at is null) Execute("DELETE FROM clipboard_group_members WHERE record_id = $id", ("$id", key));
                }
                if (changed) RecordChange();
                return at is null && limits is not null ? EnforceBudgetsInTransaction(limits) : null;
            });
            AfterWrite(plan);
        }
    }

    /// <summary>批量删除指定记录并回收不再被引用的图片。</summary>
    public int DeleteBatch(IReadOnlyList<Guid> recordIds)
    {
        if (recordIds.Count == 0) return 0;
        lock (_gate)
        {
            ThrowIfDisposed();
            var removed = 0;
            var imagePaths = new HashSet<string>(StringComparer.Ordinal);
            InTransaction(() =>
            {
                foreach (var id in recordIds)
                {
                    var key = Key(id);
                    if (Scalar<string?>("SELECT image_path FROM clipboard_records WHERE id = $id", ("$id", key)) is { } path)
                        imagePaths.Add(path);
                    using var delete = Command("DELETE FROM clipboard_records WHERE id = $id", ("$id", key));
                    removed += delete.ExecuteNonQuery();
                }
                if (removed > 0) RecordChange();
            });
            AfterWrite(imagePaths.Count == 0 ? null : new CleanupPlan([], [.. imagePaths], CleanupResult.None));
            return removed;
        }
    }

    private IReadOnlyList<ClipboardRecord> ReadGroupMembers(Guid groupId, int limit) =>
        ReadRecords(
            $"SELECT {RecordColumnsQualified} FROM clipboard_group_members m " +
            "JOIN clipboard_records r ON r.id = m.record_id " +
            "WHERE m.group_id = $gid ORDER BY m.added_at DESC, r.id DESC LIMIT $limit",
            [("$gid", Key(groupId)), ("$limit", Math.Max(1, limit))]);

    /// <summary>写入成员关系并刷新收藏夹更新时间；放进收藏夹同时写上收藏时间。</summary>
    private void InsertMembership(IReadOnlyList<Guid> recordIds, Guid groupId, DateTimeOffset date)
    {
        if (recordIds.Count == 0) return;
        var baseSeconds = UnixTime.ToSeconds(date);
        var groupKey = Key(groupId);
        for (var offset = 0; offset < recordIds.Count; offset++)
        {
            var recordKey = Key(recordIds[offset]);
            Execute(
                "UPDATE clipboard_records SET favorited_at = $at WHERE id = $id AND favorited_at IS NULL",
                ("$at", baseSeconds), ("$id", recordKey));
            // 同一批加入的成员按传入顺序排列：越靠前加入时间越新。
            var addedAt = baseSeconds - offset * 0.000_001;
            Execute(
                "INSERT INTO clipboard_group_members(group_id, record_id, added_at) " +
                "SELECT $gid, id, $added FROM clipboard_records WHERE id = $rid " +
                "ON CONFLICT(group_id, record_id) DO NOTHING",
                ("$gid", groupKey), ("$added", addedAt), ("$rid", recordKey));
        }
        TouchGroup(groupId, date);
    }

    private void TouchGroup(Guid id, DateTimeOffset date) =>
        Execute(
            "UPDATE clipboard_groups SET updated_at = MAX(updated_at, $at) WHERE id = $id",
            ("$at", UnixTime.ToSeconds(date)), ("$id", Key(id)));
}
