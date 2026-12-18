import Foundation
import SelectedCore

// MARK: - 任务收尾、重试与通知构造

extension Scheduler {

    func finish(task: Task, ok: Bool, json: JSONValue?, errorMessage: String?) {
        runningTaskId = nil
        // ⚠ 任务收尾时清掉句柄，`stop()`/新任务启动才能准确判断"在飞与否"。
        runningTask = nil
        inFlightCancelBox = nil   // 盒子随任务结束失效，`stop()` 不再置位陈旧盒
        // 任务结束后立刻重算并重挂定时器：下一个到点的任务（或失败重试）可以马上接手
        defer { tick(reason: "任务结束") }

        if ok {
            markDone(task)
            if let json {
                let target = Self.notifyTarget(task: task, json: json)
                Notifier.shared.send(title: task.notifyTitle, body: Self.notifyBody(task: task, json: json),
                                     identifier: "selected.sched.done.\(task.id).\(ChinaTime.day())",
                                     page: target.page?.rawValue, date: target.date)
                NotificationCenter.default.post(name: .engineTaskCompleted, object: task.id)
            }
            return
        }

        // ⚠ 这里**不得**用"失败文案里含「非交易日」字样"判状态（护栏 `sched_no_text_state` 盯的就是这条）：
        //   文案判定会让任何含这几个字的失败被当成**完成**（不重试、不通知 = 静默丢任务），
        //   而靠注释维持的"文案不能出现这几个字"约束迟早会破。
        //   正路是**结构化判据**（见上面 `if r?.status == "not_trading_day"`）：休市类 Job 都是
        //   **返回** `["status": "not_trading_day", …]`（**不抛错**），走 `ok == true` 那条分支。
        //
        // ⚠ 无文案也要落失败状态：`ok == false && errorMessage == nil` 若直接早退，
        //   状态仍是 `pending` → 判 `.runnable` → **立刻再次执行**（无 attempts 累加、无退避）。
        //   给个默认文案即闭合。
        markRetry(task: task, message: errorMessage ?? "任务失败（未提供原因）")
    }

    private func markDone(_ task: Task) {
        var st = states[task.id] ?? TaskRuntimeState()
        st.status = .done
        st.attempts = max(1, st.attempts)
        st.lastFailureAt = nil
        st.message = nil
        st.changedAt = Date()
        states[task.id] = st
        saveStates()
    }

    /// 可重试失败：状态置 `failed`（`ScheduleEngine` 会在窗口内按重试间隔安排重试）。
    /// 重试次数耗尽、或执行跨过了补跑窗口 → 转 `missed`（终态，UI 显式可见）。
    private func markRetry(task: Task, message msg: String) {
        let now = Date()
        var st = states[task.id] ?? TaskRuntimeState()
        st.attempts += 1
        st.lastFailureAt = now
        st.message = msg
        st.status = .failed
        st.changedAt = now
        lastError = "\(task.label): \(msg)"

        // 窗口判定（审查 #18）：必须与 `ScheduleEngine.disposition` **同一口径** ——
        // 盘中任务的补跑窗口被收回到当段收盘（第三轮 14:50 的窗口是 15:00，不是 14:50+25=15:15）。
        // 原先这里用未截断的 `dueDate + catchUpMinutes`：15:05 失败时判"窗口未过"、
        // 通知承诺"将自动重试"，而引擎下一次评估即 `outOfWindow` → 永不重试（谎报）。
        let close = ScheduleEngine.effectiveWindowClose(task.spec, on: now, policy: Self.policy)
        let windowOver = now > close
        // 下一次重试的到点时刻已在窗口外 ⇒ 重试必然被引擎拒（`outOfWindow`），
        // 同样不得承诺"将自动重试"：直接落终态，文案说真话。
        let retryAt = now.addingTimeInterval(Double(Self.policy.retryIntervalSeconds))
        let noRetryRoom = !windowOver && retryAt > close

        if st.attempts >= Self.policy.maxAttempts || windowOver || noRetryRoom {
            st.status = .missed
            let tail = windowOver ? "执行期间已超出补跑窗口"
                       : noRetryRoom ? "剩余补跑窗口不足一次重试间隔"
                       : "已重试 \(st.attempts - 1) 次仍失败"
            // ⚠ **真因必须留在 `st.message` 里**（原先这里整句换成通用文案，把传进来的真因覆盖掉了）：
            //   「调度」栏只显示这一句，而 NSLog 在这份 ad-hoc 签名包里 `log show` 读不到、
            //   有些失败分支（如 `FundFlowJob` 的日期闸门）连 `data_source_logs` 都不写
            //   ⇒ 覆盖一次就等于"事后无从知道今天为什么没出数据"。
            st.message = msg.isEmpty ? "\(tail)，当日不再重试" : "\(msg)（\(tail)，当日不再重试）"
            states[task.id] = st
            saveStates()
            lastScheduleNote = "\(task.label) \(st.message ?? "")"
            NSLog("[NOTICE] [Scheduler] 任务放弃：%@ —— %@", task.label, st.message ?? "")
            // ⚠ 文案必须与**真实原因**一致：这条分支也会被"超窗放弃"走到（那时 `attempts` 可能只有 1），
            //   恒写"已重试 N 次仍失败"会播报出与真相不符的线索。上面 `st.message` 已区分两种原因 → 直接用。
            Notifier.shared.send(title: "\(task.label)失败",
                                 body: String((st.message ?? "当日不再重试").prefix(200)),
                                 identifier: "selected.sched.fail.\(task.id).\(ChinaTime.day())")
            return
        }

        states[task.id] = st
        saveStates()
        if st.attempts == 1 {
            Notifier.shared.send(title: "\(task.label)失败",
                                 body: "\(String(msg.prefix(120)))｜将自动重试（第 \(st.attempts)/\(Self.policy.maxAttempts) 次）",
                                 identifier: "selected.sched.retry.\(task.id).\(ChinaTime.day())")
        }
        // 中间重试失败（2..<maxAttempts）静默：仅更新 lastError，避免通知轰炸
    }

    /// 任务完成通知点击后的落点：页面 +（可选）页内段落 + 报告所属日期。与 ``notifyBody(task:json:)``
    /// 放在一起，新增任务时两张表在同一段代码里，不会一个改了另一个忘。
    ///
    /// 轮次一律由 `RoundPlan` 判定：写死 `case "round1","round2","round3"` 的话，
    /// 加第 4 轮后那一轮的通知**点了不跳转**（落进 `default`），且没有任何报错。
    ///
    /// ⚠ 段落标记不能省：三轮对比已并入结果页（2026-10-29 M1），只跳页会把人放在**页面顶部**，
    ///   而通知正文写的是对比结论 —— 没有 `section` 就等于入口指错了地方。
    /// ⚠ 日期同理不能省（2026-11-09 审查 #2）：预判/验证/复盘挂在**选股日**下（T+1 产出），
    ///   落地不带日期会停在「今天」的空态（通知说就绪、页面说没生成）。
    /// 返回 `page = nil` = 该任务没有对应页面（如收盘后的抓取类），点击只把 App 带到前台。
    private static func notifyTarget(task: Task, json: JSONValue) -> (page: Page?, date: String?) {
        switch task.id {
        case "watch":      return (.watch, nil)
        case "boardheat":  return (.board, nil)
        case "etfrot":     return (.rotation, nil)
        case "indsnap":    return (.indicators, nil)
        default:           return (nil, nil)
        }
    }

    private static func notifyBody(task: Task, json: JSONValue) -> String {
        switch task.id {
        case "etfrot":
            let gate = json["gate"].bool ?? false
            if !gate {
                return "闸门关闭（沪深300ETF 在 MA120 下方）→ 100% 国债ETF"
            }
            let names = (json["picks"].array ?? []).compactMap { $0["name"].string }
            let eq = Int(((json["equity_weight"].double ?? 0) * 100).rounded())
            let picks = names.isEmpty ? "" : "｜" + names.joined(separator: "、")
            return "闸门开｜股票仓位 \(eq)%\(picks)"
        case "limitup":
            let records = json["records"].int ?? 0
            var body = "涨停 \(records) 只"
            if (json["max_boards"].int ?? 0) > 0 {
                body += "｜最高 \(json["max_boards"].int ?? 0) 连板"
                if let name = json["top_name"].string, !name.isEmpty { body += "（\(name)）" }
            }
            let s = json["zt_sentiment"]
            if !s.isNull {
                let avg = s["avg_pct"].double ?? 0
                let promo = s["promoted"].int ?? 0
                let sample = s["sample"].int ?? 0
                body += "｜昨涨停今均涨 \(String(format: "%+.2f", avg))%｜晋级 \(promo)/\(sample)"
            }
            return body
        case "boardheat":
            let records = json["records"].int ?? 0
            var body = "板块 \(records) 个"
            if (json["top_pct"].double ?? 0) > 0,
               let name = json["top_name"].string, !name.isEmpty {
                body += "｜领涨 \(name) \(String(format: "%+.2f", json["top_pct"].double ?? 0))%"
            }
            return body
        case "indsnap":
            let saved = json["saved"].int ?? 0
            let date = json["date"].string ?? ""
            return "落库 \(saved) 只｜最新日 \(date)"
        default:
            return task.label
        }
    }
}
