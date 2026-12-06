import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../data/store.dart';
import '../../desktop/windows.dart';
import '../../util/dates.dart';
import '../../util/domain.dart';
import '../admin/parent_accounts_screen.dart';
import '../contact.dart';
import '../schedule/lesson_screen.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'student_edit_screen.dart';

/// A student's portfolio: profile, subscriptions, every lesson across the
/// studio, comments and payments (StudentCardModal in index.html).
class StudentCardScreen extends StatefulWidget {
  const StudentCardScreen({super.key, required this.studentId});
  final String studentId;

  @override
  State<StudentCardScreen> createState() => _StudentCardScreenState();
}

class _StudentCardScreenState extends State<StudentCardScreen> {
  StudentPortfolio? _portfolio;
  List<Subscription>? _subs;
  List<StudentComment>? _comments;

  /// The store's refresh the portfolio was loaded after: a newer one (a
  /// sync here, or a change made in another window) reloads it.
  DateTime? _loadedAfter;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_portfolio == null) _load();
  }

  Future<void> _load() async {
    final store = context.storeRead;
    final s = store.data.studentById[widget.studentId];
    if (s == null) return;
    _loadedAfter = store.lastRefresh;
    final results = await Future.wait([
      store.portfolio(s),
      if (store.isAdmin)
        store.fetch(() => store.api.fetchSubscriptions(studentId: s.id), quiet: true)
      else
        Future.value(null),
      store.fetch(() => store.api.fetchComments(s.id), quiet: true),
    ]);
    if (!mounted) return;
    setState(() {
      _portfolio = results[0] as StudentPortfolio;
      final subs = results[1] as List<Map<String, dynamic>>?;
      _subs =
          subs?.map(Subscription.new).toList() ?? store.data.subscriptions.where((x) => x.studentId == s.id).toList();
      _subs!.sort((a, b) => b.purchasedAt.compareTo(a.purchasedAt));
      final comments = results[2] as List<Map<String, dynamic>>?;
      _comments = comments?.map(StudentComment.new).toList() ?? const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    if (_portfolio != null && store.lastRefresh != null && store.lastRefresh != _loadedAfter) {
      _loadedAfter = store.lastRefresh;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final s = store.data.studentById[widget.studentId];
    if (s == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(emoji: '🧒', title: 'Учня не знайдено'),
      );
    }
    final admin = store.isAdmin;
    final tabs = [
      const Tab(text: 'Профіль'),
      if (admin) const Tab(text: 'Абонементи'),
      const Tab(text: 'Історія'),
      const Tab(text: 'Коментарі'),
      if (admin) const Tab(text: 'Платежі'),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Картка учня'),
          actions: [
            if (AppWindows.main != null)
              IconButton(
                tooltip: 'Відкрити в окремому вікні',
                onPressed: () => AppWindows.main!.openStudent(s),
                icon: const Icon(Icons.open_in_new_rounded),
              ),
            IconButton(
              tooltip: 'Редагувати',
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentEditScreen(student: s))),
              icon: const Icon(Icons.edit_rounded),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(118),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      Avatar(initial: s.initial, url: admin ? s.photo : null, size: 56),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(s.name, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelStyle: const TextStyle(fontFamily: 'Exo2', fontWeight: FontWeight.w700, fontSize: 14),
                  tabs: tabs,
                ),
              ],
            ),
          ),
        ),
        body: _portfolio == null
            ? const LoadingView(text: 'Завантаження портфоліо…')
            : TabBarView(
                children: [
                  _ProfileTab(student: s, portfolio: _portfolio!),
                  if (admin) _SubscriptionsTab(subs: _subs ?? const [], onChanged: _load),
                  _HistoryTab(portfolio: _portfolio!),
                  _CommentsTab(student: s, server: _comments ?? const [], onAdded: _load),
                  if (admin) _PaymentsTab(portfolio: _portfolio!),
                ],
              ),
      ),
    );
  }
}

class _ProfileTab extends StatelessWidget {
  const _ProfileTab({required this.student, required this.portfolio});
  final Student student;
  final StudentPortfolio portfolio;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final courses = {for (final l in portfolio.lessons) ?l.course}.toList();
    final first = portfolio.lessons.length <= 1;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (portfolio.offline)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Tag('Без інтернету: показано лише збережене на телефоні', icon: Icons.cloud_off_rounded),
          ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: StatTile(
                  icon: Icons.event_rounded,
                  value: '${portfolio.lessons.length}',
                  label: 'занять всього',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(icon: Icons.category_rounded, value: '${courses.length}', label: 'напрямків'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  icon: Icons.auto_awesome_rounded,
                  value: first ? 'Так' : 'Ні',
                  label: 'відвідує вперше',
                  color: first ? c.vr : c.inkSoft,
                  soft: first ? c.vrSoft : c.sand,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (student.parentsName.isNotEmpty)
                  InfoRow(
                    label: 'Батьки',
                    child: Text(student.parentsName, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                if (student.phone != null)
                  InfoRow(
                    label: 'Телефон (екстрений контакт)',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(student.phone!, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        const SizedBox(height: 8),
                        ContactButtons(phone: student.phone!),
                      ],
                    ),
                  ),
                if (student.birthday != null)
                  InfoRow(label: 'День народження', child: Text(formatDateDMY(student.birthday))),
                if (courses.isNotEmpty)
                  InfoRow(
                    label: 'Напрямки, які вивчає',
                    child: Wrap(spacing: 6, runSpacing: 6, children: [for (final co in courses) CourseTag(co)]),
                  ),
                if (student.notes != null) InfoRow(label: 'Нотатки', child: Text(student.notes!)),
                if (context.store.isSuperAdmin && !portfolio.offline) StudentParentAccess(student: student),
                if (student.parentsName.isEmpty && student.phone == null && student.birthday == null && courses.isEmpty)
                  Text('Контакти ще не заповнені.', style: TextStyle(color: c.inkSoft)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SubscriptionsTab extends StatelessWidget {
  const _SubscriptionsTab({required this.subs, required this.onChanged});
  final List<Subscription> subs;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final store = context.storeRead;
    final c = context.c;
    if (subs.isEmpty) {
      return ListView(
        children: const [EmptyState(emoji: '💳', title: 'Ще немає жодного абонемента')],
      );
    }

    Future<void> update(Subscription s, Map<String, dynamic> patch) async {
      if (await store.online(() => store.api.updateSubscription(s.id, patch))) onChanged();
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final s in subs)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Opacity(
              opacity: s.status == 'cancelled' || s.status == 'transferred' ? 0.55 : 1,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(s.course, style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          Text(
                            '${s.remainingLessons}/${s.totalLessons}',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: c.brandText),
                          ),
                        ],
                      ),
                      Text(
                        [
                          subscriptionStatusLabel(s.status),
                          if (s.totalPrice > 0) formatMoney(s.totalPrice),
                          ?optionLabel(subscriptionPaymentMethods, s.paymentMethod),
                        ].join(' · '),
                        style: TextStyle(color: c.inkSoft),
                      ),
                      if (s.transferredFrom != null)
                        Text(
                          'Перенесено з курсу «${subs.where((x) => x.id == s.transferredFrom).firstOrNull?.course ?? '—'}» · '
                          '${s.surchargeAmount > 0 ? 'доплата ${formatMoney(s.surchargeAmount)}${s.surchargeMethod == null ? '' : ' (${optionLabel(subscriptionPaymentMethods, s.surchargeMethod)?.toLowerCase()})'}' : 'без доплати'}',
                          style: TextStyle(color: c.inkSoft, fontSize: 12.5),
                        ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              final d = await showDatePicker(
                                context: context,
                                initialDate: s.purchaseDate.length == 10 ? parseDate(s.purchaseDate) : DateTime.now(),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                              );
                              if (d != null) update(s, {'purchased_at': '${isoDate(d)}T00:00:00Z'});
                            },
                            icon: const Icon(Icons.event_rounded, size: 18),
                            label: Text('Куплено ${formatDateDMY(s.purchaseDate)}'),
                          ),
                          for (final pm in subscriptionPaymentMethods)
                            PickChip(
                              label: Text(pm.label),
                              selected: s.paymentMethod == pm.value,
                              onSelected: (_) =>
                                  update(s, {'payment_method': s.paymentMethod == pm.value ? null : pm.value}),
                            ),
                          if (s.paymentMethod == null) Tag('Не вказано оплату', color: c.alertText, soft: c.alertSoft),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            'Залишок',
                            style: TextStyle(color: c.inkSoft, fontWeight: FontWeight.w700),
                          ),
                          IconButton(
                            onPressed: s.remainingLessons <= 0
                                ? null
                                : () => update(s, {'remaining_lessons': s.remainingLessons - 1}),
                            icon: const Icon(Icons.remove_circle_outline_rounded),
                          ),
                          Text('${s.remainingLessons}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          IconButton(
                            onPressed: s.remainingLessons >= s.totalLessons
                                ? null
                                : () => update(s, {
                                    'remaining_lessons': s.remainingLessons + 1,
                                    if (s.status == 'completed') 'status': 'active',
                                  }),
                            icon: const Icon(Icons.add_circle_outline_rounded),
                          ),
                          const Spacer(),
                          if (s.isActive)
                            TextButton(
                              onPressed: () async {
                                if (await showTransferSubscriptionDialog(context, s) == true) onChanged();
                              },
                              child: const Text('Перенести'),
                            ),
                          if (s.status != 'transferred')
                            TextButton(
                              onPressed: () => update(s, {'status': s.status == 'cancelled' ? 'active' : 'cancelled'}),
                              child: Text(s.status == 'cancelled' ? 'Відновити' : 'Скасувати'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Text(
          'Залишок можна виправити вручну, якщо сталася помилка. «Перенести» — якщо дитина переходить на інший '
          'курс чи в іншу групу: залишок занять переходить разом із нею.',
          style: TextStyle(color: c.inkSoft, fontSize: 12.5),
        ),
      ],
    );
  }
}

class _HistoryTab extends StatelessWidget {
  const _HistoryTab({required this.portfolio});
  final StudentPortfolio portfolio;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.c;
    final lessons = portfolio.lessons.reversed.toList();
    if (lessons.isEmpty) {
      return ListView(
        children: const [EmptyState(emoji: '📭', title: 'Ще немає жодного заняття')],
      );
    }
    final firstId = portfolio.lessons.first.id;
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: lessons.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final l = lessons[i];
        final teacher = store.data.profileById[l.ownerId];
        final att = portfolio.attendanceByLesson[l.id];
        final w = portfolio.workByLesson[l.id];
        final printable = lessonPrintsFor(l, att) && (att?.isPresent ?? false);
        final known = store.data.lessonById.containsKey(l.id);
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: known
                ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LessonScreen(lessonId: l.id)))
                : null,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DateBadge(l.date, time: l.time),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.theme, style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (teacher != null) Tag(teacher.fullName, icon: Icons.person_rounded),
                            if (l.course != null) CourseTag(l.course!),
                            Tag(lessonFormatLabel(l, att)),
                            if (l.room != null) Tag(l.room!),
                            if (l.id == firstId) Tag('Перше заняття', color: c.vr, soft: c.vrSoft),
                            if (att != null)
                              Tag(
                                optionLabel(attendanceStatuses, att.status) ?? att.status,
                                color: att.isPresent ? c.successText : c.alertText,
                                soft: att.isPresent ? c.successSoft : c.alertSoft,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (printable) ...[
                    const SizedBox(width: 8),
                    Column(
                      children: [
                        WorkPhoto(work: w, size: 44),
                        const SizedBox(height: 4),
                        Icon(Icons.print_rounded, size: 16, color: (w?.printed ?? false) ? c.successText : c.alertText),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CommentsTab extends StatefulWidget {
  const _CommentsTab({required this.student, required this.server, required this.onAdded});
  final Student student;
  final List<StudentComment> server;
  final VoidCallback onAdded;

  @override
  State<_CommentsTab> createState() => _CommentsTabState();
}

class _CommentsTabState extends State<_CommentsTab> {
  final _draft = TextEditingController();

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.c;
    final known = widget.server.map((x) => x.id).toSet();
    final comments = [
      ...store.pendingComments(widget.student.id).where((x) => !known.contains(x.id)),
      ...widget.server,
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _draft,
          minLines: 2,
          maxLines: 5,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(hintText: 'Додати коментар про учня…'),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _draft.text.trim().isEmpty
                ? null
                : () async {
                    final body = _draft.text.trim();
                    _draft.clear();
                    setState(() {});
                    await store.addComment(widget.student.id, body);
                  },
            child: const Text('Додати'),
          ),
        ),
        const SizedBox(height: 8),
        if (comments.isEmpty)
          const EmptyState(emoji: '💬', title: 'Ще немає коментарів')
        else
          for (final cm in comments)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              store.data.profileById[cm.authorId]?.fullName ?? 'Невідомо',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                          if (cm.pending) Icon(Icons.cloud_upload_rounded, size: 16, color: c.alertText),
                          if (cm.createdAt.length >= 10)
                            Text(
                              formatDateDMY(_localDate(cm.createdAt)),
                              style: TextStyle(color: c.inkSoft, fontSize: 12),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(cm.body),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }

  static String _localDate(String ts) {
    final t = DateTime.tryParse(ts);
    return t == null ? ts.substring(0, 10) : isoDate(t.toLocal());
  }
}

class _PaymentsTab extends StatelessWidget {
  const _PaymentsTab({required this.portfolio});
  final StudentPortfolio portfolio;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final lessonById = {for (final l in portfolio.lessons) l.id: l};
    final payments = portfolio.attendanceByLesson.values.where((a) => a.paymentMethod != null).toList()
      ..sort((a, b) => (lessonById[b.lessonId]?.sortKey ?? '').compareTo(lessonById[a.lessonId]?.sortKey ?? ''));
    final total = payments.fold<double>(0, (sum, p) => sum + p.amount);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        StatTile(
          icon: Icons.payments_rounded,
          value: formatMoney(total),
          label: 'сплачено всього',
          color: c.successText,
          soft: c.successSoft,
        ),
        const SizedBox(height: 12),
        if (payments.isEmpty)
          const EmptyState(emoji: '💰', title: 'Ще немає жодної оплати')
        else
          for (final p in payments)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      if (lessonById[p.lessonId] != null) ...[
                        DateBadge(lessonById[p.lessonId]!.date),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              lessonById[p.lessonId]?.theme ?? 'Заняття видалено',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              children: [
                                Tag(optionLabel(paymentMethods, p.paymentMethod) ?? '${p.paymentMethod}'),
                                if (p.discountPercent > 0) Tag('−${p.discountPercent.round()}%'),
                              ],
                            ),
                          ],
                        ),
                      ),
                      // From a subscription: no money that day (counted
                      // when the subscription was bought, sql/0024).
                      if (p.paymentMethod == 'subscription')
                        Text(
                          'з абонемента',
                          style: TextStyle(fontWeight: FontWeight.w700, color: c.inkSoft),
                        )
                      else
                        Text(
                          formatMoney(p.amount),
                          style: TextStyle(fontWeight: FontWeight.w800, color: c.successText),
                        ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

String subscriptionStatusLabel(String status) => switch (status) {
  'cancelled' => 'Скасовано',
  'transferred' => 'Перенесено на інший курс',
  'completed' => 'Використано повністю',
  _ => 'Активний',
};

/// Moves the lessons left on [sub] to another course or group
/// (transfer_subscription, sql/0024). When a lesson from a subscription
/// costs more there, the admin picks: re-credit with an extra payment or
/// without one. True once moved.
/// From a lesson, [course], [format] and [date] are that lesson's.
Future<bool?> showTransferSubscriptionDialog(
  BuildContext context,
  Subscription sub, {
  String? course,
  String? format,
  String? date,
}) => showDialog<bool>(
  context: context,
  builder: (_) => _TransferDialog(sub: sub, course: course, format: format, date: date),
);

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({required this.sub, this.course, this.format, this.date});
  final Subscription sub;
  final String? course;
  final String? format;
  final String? date;

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  late String? _course = widget.course;
  late String _format = widget.format ?? 'group';
  late DateTime _date = widget.date == null ? DateTime.now() : parseDate(widget.date!);
  final _surcharge = TextEditingController();
  String? _method;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _surcharge.dispose();
    super.dispose();
  }

  Subscription get sub => widget.sub;
  double get _oldPerLesson => sub.totalLessons > 0 ? sub.totalPrice / sub.totalLessons : 0;

  /// A rate card's subscription price is for 4 lessons.
  double _newPerLesson(BuildContext context) {
    final card = context.storeRead.data.rateCardByCourse[_course];
    if (card == null) return 0;
    final price = card.value('price_sub_$_format') ?? 0;
    return (price > 0 ? price : (card.value('price_subscription') ?? 0)) / 4;
  }

  void _chooseCourse(String course) {
    final store = context.storeRead;
    // The format the child already has lessons in on that course, if any.
    final lessons = store.data.lessons.where((l) => l.course == course && l.studentIds.contains(sub.studentId)).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    setState(() {
      _course = course;
      if (lessons.isNotEmpty) _format = lessons.first.format;
      _surcharge.clear();
    });
  }

  Future<void> _transfer({required bool withSurcharge}) async {
    if (_course == null) return setState(() => _error = 'Оберіть курс');
    final amount = withSurcharge ? double.tryParse(_surcharge.text.trim().replaceAll(',', '.')) ?? 0 : 0.0;
    if (withSurcharge && amount <= 0) return setState(() => _error = 'Вкажіть суму доплати');
    if (withSurcharge && _method == null) return setState(() => _error = 'Вкажіть, як внесено доплату');
    setState(() {
      _error = null;
      _saving = true;
    });
    final store = context.storeRead;
    final ok = await store.online(
      () => store.api.transferSubscription(
        id: sub.id,
        course: _course!,
        surcharge: amount,
        surchargeMethod: _method,
        date: isoDate(_date),
      ),
      done: withSurcharge ? 'Абонемент перенесено, доплата ${formatMoney(amount)}' : 'Абонемент перенесено',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final left = sub.remainingLessons;
    final newPerLesson = _course == null ? 0.0 : _newPerLesson(context);
    final dearer = _course != null && newPerLesson - _oldPerLesson > 0.005;
    final cheaper = _course != null && newPerLesson > 0 && _oldPerLesson - newPerLesson > 0.005;
    final difference = ((newPerLesson - _oldPerLesson) * left * 100).round() / 100;
    if (dearer && _surcharge.text.isEmpty) {
      _surcharge.text = difference == difference.roundToDouble()
          ? '${difference.round()}'
          : difference.toStringAsFixed(2);
    }
    final lessonsText = pluralUk(left, 'заняття', 'заняття', 'занять');

    return AlertDialog(
      title: const Text('Перенести абонемент', style: TextStyle(fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${sub.course} → залишок $lessonsText${_oldPerLesson > 0 ? ' по ${formatMoney(_oldPerLesson)}' : ''}. '
                'Абонемент переходить разом із дитиною на інший курс чи групу.',
                style: TextStyle(color: c.inkSoft),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _course,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Новий курс'),
                hint: const Text('Оберіть курс…'),
                items: [for (final course in courseOptions) DropdownMenuItem(value: course, child: Text(course))],
                onChanged: (v) => v == null ? null : _chooseCourse(v),
              ),
              const SizedBox(height: 12),
              Text(
                'Формат занять',
                style: TextStyle(color: c.inkSoft, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in formatOptions)
                    PickChip(
                      label: Text(f.label),
                      selected: _format == f.value,
                      onSelected: (_) => setState(() {
                        _format = f.value;
                        _surcharge.clear();
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setState(() => _date = d);
                },
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Text('Діє з ${formatDateDMY(isoDate(_date))}'),
              ),
              if (dearer) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.brandSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.brand),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Ціна відрізняється',
                        style: TextStyle(color: c.brandText, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'На курсі «$_course» (${formatLabel(_format)}) заняття з абонемента коштує '
                        '${formatMoney(newPerLesson)}, а в поточному абонементі — ${formatMoney(_oldPerLesson)}. '
                        'Різниця за $lessonsText: ${formatMoney(difference)}.',
                        style: TextStyle(color: c.inkSoft, fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _surcharge,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Доплата', suffixText: 'грн', isDense: true),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final pm in subscriptionPaymentMethods)
                            PickChip(
                              label: Text(pm.label),
                              selected: _method == pm.value,
                              onSelected: (_) => setState(() => _method = pm.value),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              if (cheaper)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'На новому курсі заняття з абонемента дешевше (${formatMoney(newPerLesson)}). '
                    'Заняття перенесуться за ціною поточного абонемента.',
                    style: TextStyle(color: c.inkSoft, fontSize: 12.5),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: TextStyle(color: c.danger, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Скасувати')),
        if (dearer) ...[
          OutlinedButton(
            onPressed: _saving ? null : () => _transfer(withSurcharge: false),
            child: const Text('Перезарахувати без доплати'),
          ),
          FilledButton(
            onPressed: _saving ? null : () => _transfer(withSurcharge: true),
            child: const Text('Перезарахувати з доплатою'),
          ),
        ] else
          FilledButton(
            onPressed: _saving || _course == null ? null : () => _transfer(withSurcharge: false),
            child: const Text('Перенести'),
          ),
      ],
    );
  }
}
