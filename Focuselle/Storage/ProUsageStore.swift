
import Foundation

extension FocusStore {
    private func prepareProUsage() throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS pro_usage_local(
                id INTEGER PRIMARY KEY,
                bundle_id TEXT NOT NULL,
                starts_at REAL NOT NULL,
                ends_at REAL NOT NULL CHECK(ends_at > starts_at)
            )
            """)
        try database.execute("CREATE INDEX IF NOT EXISTS pro_usage_local_range ON pro_usage_local(ends_at)")
    }

    private func pruneProUsage(now:Date) throws {
        let cutoff=Calendar.current.date(byAdding:.day,value:-14,to:now) ?? now
        try database.execute("DELETE FROM pro_usage_local WHERE ends_at < ?",[.date(cutoff)])
    }

    /// Retain only closed foreground samples; adjacent samples are merged
    /// without filling gaps. An old binary safely ignores the additive table.
    func appendProUsage(_ spans:[ProUsageSpan],now:Date) throws {
        guard !spans.isEmpty else{return}
        try prepareProUsage()
        try database.transaction {
            try pruneProUsage(now:now)
            let cutoff=Calendar.current.date(byAdding:.day,value:-14,to:now) ?? now
            for row in spans.sorted(by:{$0.start<$1.start}) where row.valid && row.start>=cutoff && row.end<=now.addingTimeInterval(1) {
                let last=try database.rows("SELECT id,bundle_id,starts_at,ends_at FROM pro_usage_local ORDER BY ends_at DESC LIMIT 1").first
                if let last,let end=last["ends_at"]?.number {
                    guard row.start.timeIntervalSince1970>=end-0.01 else{continue}
                    if last["bundle_id"]?.text==row.bundleID,abs(end-row.start.timeIntervalSince1970)<0.01,let id=last["id"],
                       let begin=last["starts_at"]?.number,LocalDay.string(Date(timeIntervalSince1970:begin))==LocalDay.string(row.start) {
                        try database.execute("UPDATE pro_usage_local SET ends_at=? WHERE id=?",[.date(row.end),id]);continue
                    }
                }
                try database.execute("INSERT INTO pro_usage_local(bundle_id,starts_at,ends_at) VALUES(?,?,?)",
                    [.text(row.bundleID),.date(row.start),.date(row.end)])
            }
        }
    }

    func proUsage(on day:Date,now:Date)throws->[ProUsageSpan] {
            try prepareProUsage();try pruneProUsage(now:now)
            let start=Calendar.current.startOfDay(for:day)
            guard let end=Calendar.current.date(byAdding:.day,value:1,to:start) else{return []}
            return try database.rows("SELECT bundle_id,starts_at,ends_at FROM pro_usage_local WHERE ends_at>? AND starts_at<? ORDER BY starts_at LIMIT 10000",[.date(start),.date(end)]).compactMap{row in
                guard let id=row["bundle_id"]?.text,let a=row["starts_at"]?.number,let b=row["ends_at"]?.number else{return nil}
                let value=ProUsageSpan(bundleID:id,start:Date(timeIntervalSince1970:a),end:Date(timeIntervalSince1970:b))
                return value.valid ? value:nil
            }
    }

    func deleteProUsage(bundleID:String?=nil) throws {
        try prepareProUsage()
        if let bundleID {try database.execute("DELETE FROM pro_usage_local WHERE bundle_id=?",[.text(bundleID)])}
        else {try database.execute("DELETE FROM pro_usage_local")}
    }
}
