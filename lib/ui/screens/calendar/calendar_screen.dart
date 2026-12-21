import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../data/services/calendar_integration_service.dart';
import '../../../domain/models/recurrence_rule.dart';
import '../../../domain/models/task_item.dart';
import '../../../state/app_state.dart';
import '../../../state/integration_state.dart';
import '../../theme/app_theme.dart';
import '../home/widgets/add_edit_task_dialog.dart';

enum _CalendarViewMode { day, week, month }

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  static const int _startHour = 7;
  static const int _endHour = 22;
  static const double _hourHeight = 56;

  bool _isSyncing = false;
  bool _viewInitialized = false;
  _CalendarViewMode _viewMode = _CalendarViewMode.week;
  DateTime _focusedDay = DateTime.now();
  DateTime _selectedDay = DateTime.now();

  DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  DateTime _startOfWeek(DateTime dt) {
    final d = _dateOnly(dt);
    return d.subtract(Duration(days: d.weekday - 1)); // Monday
  }

  Future<void> _syncNow() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);
    try {
      await ref.read(connectedAccountsProvider.notifier).syncNow();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Calendar events synced'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sync failed: ${e.toString().replaceFirst('Exception: ', '')}'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  void _stepPeriod(int delta) {
    setState(() {
      switch (_viewMode) {
        case _CalendarViewMode.day:
          _focusedDay = _focusedDay.add(Duration(days: delta));
          _selectedDay = _focusedDay;
          break;
        case _CalendarViewMode.week:
          _focusedDay = _focusedDay.add(Duration(days: delta * 7));
          _selectedDay = _focusedDay;
          break;
        case _CalendarViewMode.month:
          _focusedDay = DateTime(_focusedDay.year, _focusedDay.month + delta, 1);
          break;
      }
    });
  }

  void _jumpToToday() {
    final now = DateTime.now();
    setState(() {
      _focusedDay = now;
      _selectedDay = now;
    });
  }

  void _openEventAsTask(ExternalCalendarEvent event) {
    final categories = ref.read(categoriesProvider);
    final profile = ref.read(profileProvider);
    final suggestedDue = event.startTime.toLocal().subtract(const Duration(hours: 2));
    final descParts = <String>[
      'Prep for ${event.title}',
      if (event.location.isNotEmpty) 'Location: ${event.location}',
      if (event.meetingUrl != null && event.meetingUrl!.isNotEmpty) 'Link: ${event.meetingUrl}',
    ];

    showDialog(
      context: context,
      builder: (_) => AddEditTaskDialog(
        categories: categories,
        numImportanceLevels: profile.numImportanceLevels,
        customLevelNames: profile.levelNames,
        profile: profile,
        initialTitle: 'Prep: ${event.title}',
        initialDescription: descParts.join('\n'),
        initialCategoryId: categories.any((c) => c.id == 'work') ? 'work' : 'all',
        initialDueDate: suggestedDue,
        initialImportance: 3.clamp(1, profile.numImportanceLevels),
        onSave: ({
          required String title,
          String? description,
          required String categoryId,
          required int baseImportance,
          DateTime? dueDate,
          List<String> attachmentPaths = const [],
          RecurrenceRule? recurrenceRule,
          List<SubtaskItem> subtasks = const [],
        }) {
          ref.read(tasksProvider.notifier).addTask(
                title: title,
                description: description,
                categoryId: categoryId,
                baseImportance: baseImportance,
                dueDate: dueDate,
                attachmentPaths: attachmentPaths,
                recurrenceRule: recurrenceRule,
                subtasks: subtasks,
                calendarEventId: event.id,
              );
          ref.read(externalEventsProvider.notifier).markEventLinked(event);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Added task "$title"')),
          );
        },
      ),
    );
  }

  void _openNewTaskForDate(DateTime date, {int? hour}) {
    final categories = ref.read(categoriesProvider);
    final profile = ref.read(profileProvider);
    final activeCategoryId = ref.read(activeCategoryTabProvider);
    final initialDue = DateTime(
      date.year,
      date.month,
      date.day,
      hour ?? 17,
      0,
    );

    showDialog(
      context: context,
      builder: (_) => AddEditTaskDialog(
        categories: categories,
        numImportanceLevels: profile.numImportanceLevels,
        customLevelNames: profile.levelNames,
        profile: profile,
        initialCategoryId: activeCategoryId,
        initialDueDate: initialDue,
        onSave: ({
          required String title,
          String? description,
          required String categoryId,
          required int baseImportance,
          DateTime? dueDate,
          List<String> attachmentPaths = const [],
          RecurrenceRule? recurrenceRule,
          List<SubtaskItem> subtasks = const [],
        }) {
          ref.read(tasksProvider.notifier).addTask(
                title: title,
                description: description,
                categoryId: categoryId,
                baseImportance: baseImportance,
                dueDate: dueDate,
                attachmentPaths: attachmentPaths,
                recurrenceRule: recurrenceRule,
                subtasks: subtasks,
              );
        },
      ),
    );
  }

  void _openEditTask(TaskItem task) {
    final categories = ref.read(categoriesProvider);
    final profile = ref.read(profileProvider);

    showDialog(
      context: context,
      builder: (_) => AddEditTaskDialog(
        existingTask: task,
        categories: categories,
        numImportanceLevels: profile.numImportanceLevels,
        customLevelNames: profile.levelNames,
        profile: profile,
        onSave: ({
          required String title,
          String? description,
          required String categoryId,
          required int baseImportance,
          DateTime? dueDate,
          List<String> attachmentPaths = const [],
          RecurrenceRule? recurrenceRule,
          List<SubtaskItem> subtasks = const [],
        }) {
          ref.read(tasksProvider.notifier).updateTask(
                task.copyWith(
                  title: title,
                  description: description,
                  categoryId: categoryId,
                  baseImportance: baseImportance,
                  dueDate: dueDate,
                  clearDueDate: dueDate == null,
                  attachmentPaths: attachmentPaths,
                  subtasks: subtasks,
                ),
              );
        },
        onMarkDone: (id) => ref.read(tasksProvider.notifier).markCompleted(id),
        onMarkInProgress: (id) => ref.read(tasksProvider.notifier).toggleInProgress(id),
        onMarkIgnored: (id) => ref.read(tasksProvider.notifier).markIgnored(id),
        onDelete: (id) => ref.read(tasksProvider.notifier).deleteTask(id),
      ),
    );
  }

  String _headerRangeLabel() {
    switch (_viewMode) {
      case _CalendarViewMode.day:
        return DateFormat('EEE, MMM d, yyyy').format(_selectedDay);
      case _CalendarViewMode.week:
        final start = _startOfWeek(_focusedDay);
        final end = start.add(const Duration(days: 6));
        if (start.month == end.month) {
          return '${DateFormat('MMM d').format(start)} – ${DateFormat('d, yyyy').format(end)}';
        }
        return '${DateFormat('MMM d').format(start)} – ${DateFormat('MMM d, yyyy').format(end)}';
      case _CalendarViewMode.month:
        return DateFormat('MMMM yyyy').format(_focusedDay);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 840;
    final isMobile = width < 600;
    if (!_viewInitialized) {
      _viewInitialized = true;
      _viewMode = isWide ? _CalendarViewMode.week : _CalendarViewMode.month;
    }

    final eventsAsync = ref.watch(externalEventsProvider);
    final events = eventsAsync.value ?? const <ExternalCalendarEvent>[];
    final profile = ref.watch(profileProvider);
    final activeTasks = ref
        .watch(tasksProvider)
        .where((t) => !t.isCompleted && !t.isIgnored && t.dueDate != null)
        .toList();

    final pad = isWide ? 24.0 : 16.0;

    return Scaffold(
      body: Column(
        children: [
          // Clean Calendar Header (Connected Calendars live in Settings)
          Container(
            padding: EdgeInsets.fromLTRB(pad, isWide ? 20 : 12, pad, 12),
            decoration: const BoxDecoration(
              color: AppColors.background,
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      'Calendar',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    if (_isSyncing)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                        ),
                      )
                    else if (isMobile)
                      IconButton(
                        tooltip: 'Sync calendars',
                        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                        onPressed: _syncNow,
                        icon: const Icon(Icons.sync, size: 20, color: AppColors.textSecondary),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _syncNow,
                        icon: const Icon(Icons.sync, size: 16, color: AppColors.textSecondary),
                        label: const Text('Sync'),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Previous',
                          constraints: BoxConstraints(
                            minWidth: isMobile ? 44 : 32,
                            minHeight: isMobile ? 44 : 32,
                          ),
                          onPressed: () => _stepPeriod(-1),
                          icon: const Icon(Icons.chevron_left, size: 20),
                        ),
                        OutlinedButton(
                          onPressed: _jumpToToday,
                          style: OutlinedButton.styleFrom(
                            minimumSize: Size(0, isMobile ? 40 : 32),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: const Text('Today', style: TextStyle(fontSize: 12)),
                        ),
                        IconButton(
                          tooltip: 'Next',
                          constraints: BoxConstraints(
                            minWidth: isMobile ? 44 : 32,
                            minHeight: isMobile ? 44 : 32,
                          ),
                          onPressed: () => _stepPeriod(1),
                          icon: const Icon(Icons.chevron_right, size: 20),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _headerRangeLabel(),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    SegmentedButton<_CalendarViewMode>(
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        visualDensity: isMobile ? VisualDensity.standard : VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(value: _CalendarViewMode.day, label: Text('Day')),
                        ButtonSegment(value: _CalendarViewMode.week, label: Text('Week')),
                        ButtonSegment(value: _CalendarViewMode.month, label: Text('Month')),
                      ],
                      selected: {_viewMode},
                      onSelectionChanged: (sel) => setState(() => _viewMode = sel.first),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (eventsAsync.isLoading && events.isEmpty)
            const LinearProgressIndicator(minHeight: 2, color: AppColors.primary),

          // Active Calendar Surface
          Expanded(
            child: switch (_viewMode) {
              _CalendarViewMode.month => _buildMonthView(events, activeTasks, profile.numImportanceLevels, isWide),
              _CalendarViewMode.week => _buildWeekView(events, activeTasks, profile.numImportanceLevels, width),
              _CalendarViewMode.day => _buildDayView(events, activeTasks, profile.numImportanceLevels, pad),
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openNewTaskForDate(_selectedDay),
        backgroundColor: AppColors.actionBg,
        foregroundColor: AppColors.actionFg,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add Task', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
      ),
    );
  }

  // --- Month Grid View ---
  Widget _buildMonthView(
    List<ExternalCalendarEvent> events,
    List<TaskItem> tasks,
    int totalLevels,
    bool isWide,
  ) {
    final firstOfMonth = DateTime(_focusedDay.year, _focusedDay.month, 1);
    final leadingDays = firstOfMonth.weekday - 1;
    final gridStart = firstOfMonth.subtract(Duration(days: leadingDays));
    final today = _dateOnly(DateTime.now());
    final selectedEvents = events.where((e) => _isSameDay(e.startTime.toLocal(), _selectedDay)).toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    final selectedTasks = tasks.where((t) => _isSameDay(t.dueDate!.toLocal(), _selectedDay)).toList()
      ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));

    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return ListView(
      padding: EdgeInsets.fromLTRB(isWide ? 24 : 12, 12, isWide ? 24 : 12, 96),
      children: [
        // Weekday strip
        Row(
          children: weekdays
              .map(
                (w) => Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(w, style: AppTheme.mono(11, color: AppColors.textMuted)),
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        // 6x7 Month grid
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: isWide ? 1.35 : 0.88,
            ),
            itemCount: 42,
            itemBuilder: (context, idx) {
              final day = gridStart.add(Duration(days: idx));
              final inMonth = day.month == _focusedDay.month;
              final isToday = _isSameDay(day, today);
              final isSelected = _isSameDay(day, _selectedDay);
              final dayEvents = events.where((e) => _isSameDay(e.startTime.toLocal(), day)).toList();
              final dayTasks = tasks.where((t) => _isSameDay(t.dueDate!.toLocal(), day)).toList();

              return InkWell(
                onTap: () => setState(() => _selectedDay = day),
                onDoubleTap: () => _openNewTaskForDate(day),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppColors.surfaceLight
                        : (inMonth ? AppColors.surface : AppColors.background.withValues(alpha: 0.6)),
                    border: Border.all(
                      color: isSelected ? AppColors.primary : AppColors.border,
                      width: isSelected ? 1.2 : 0.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: isToday
                                ? const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle)
                                : null,
                            child: Text(
                              '${day.day}',
                              style: AppTheme.mono(
                                11,
                                color: isToday
                                    ? AppColors.actionFg
                                    : (inMonth ? AppColors.textPrimary : AppColors.textMuted),
                                weight: isToday ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (dayEvents.length + dayTasks.length > (isWide ? 2 : 3))
                            Text(
                              '+${dayEvents.length + dayTasks.length - (isWide ? 2 : 3)}',
                              style: AppTheme.mono(10, color: AppColors.textMuted),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (isWide) ...[
                        ...dayEvents.take(1).map((ev) => _miniPill(ev.title, _eventColor(ev.source))),
                        ...dayTasks.take(1).map(
                              (t) => _miniPill(
                                t.title,
                                AppColors.forPriorityLevel(t.effectiveImportance, totalLevels: totalLevels),
                              ),
                            ),
                      ] else
                        Wrap(
                          spacing: 3,
                          runSpacing: 3,
                          children: [
                            ...dayEvents.take(2).map((ev) => _dot(_eventColor(ev.source))),
                            ...dayTasks.take(2).map(
                                  (t) => _dot(
                                    AppColors.forPriorityLevel(t.effectiveImportance, totalLevels: totalLevels),
                                  ),
                                ),
                          ],
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),

        // Selected Day Panel
        _buildSelectedDayPanel(selectedEvents, selectedTasks, totalLevels),
      ],
    );
  }

  // --- Week Grid View ---
  Widget _buildWeekView(
    List<ExternalCalendarEvent> events,
    List<TaskItem> tasks,
    int totalLevels,
    double viewportWidth,
  ) {
    final weekStart = _startOfWeek(_focusedDay);
    final days = List.generate(7, (i) => weekStart.add(Duration(days: i)));
    final today = _dateOnly(DateTime.now());
    final gridWidth = viewportWidth < 760 ? 760.0 : viewportWidth - 260;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: gridWidth < 700 ? 700 : gridWidth,
        child: Column(
          children: [
            // Day column headers
            Container(
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 56),
                  ...days.map((d) {
                    final isToday = _isSameDay(d, today);
                    final isSelected = _isSameDay(d, _selectedDay);
                    return Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _selectedDay = d),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            border: const Border(left: BorderSide(color: AppColors.border)),
                            color: isSelected ? AppColors.surfaceLight : null,
                          ),
                          child: Column(
                            children: [
                              Text(
                                DateFormat('EEE').format(d),
                                style: AppTheme.mono(11, color: isToday ? AppColors.primary : AppColors.textMuted),
                              ),
                              const SizedBox(height: 2),
                              Container(
                                width: 26,
                                height: 26,
                                alignment: Alignment.center,
                                decoration: isToday
                                    ? const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle)
                                    : null,
                                child: Text(
                                  '${d.day}',
                                  style: AppTheme.mono(
                                    13,
                                    color: isToday ? AppColors.actionFg : AppColors.textPrimary,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),

            // Hourly timeline grid
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 88),
                child: SizedBox(
                  height: (_endHour - _startHour + 1) * _hourHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Hour gutter
                      SizedBox(
                        width: 56,
                        child: Column(
                          children: [
                            for (int h = _startHour; h <= _endHour; h++)
                              SizedBox(
                                height: _hourHeight,
                                child: Align(
                                  alignment: Alignment.topRight,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 8, top: 2),
                                    child: Text(
                                      '${h.toString().padLeft(2, '0')}:00',
                                      style: AppTheme.mono(10, color: AppColors.textMuted),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      // 7 day columns
                      ...days.map((day) {
                        final dayEvents = events.where((e) => _isSameDay(e.startTime.toLocal(), day)).toList();
                        final dayTasks = tasks.where((t) => _isSameDay(t.dueDate!.toLocal(), day)).toList();
                        return Expanded(
                          child: _buildTimelineColumn(
                            day: day,
                            isToday: _isSameDay(day, today),
                            events: dayEvents,
                            tasks: dayTasks,
                            totalLevels: totalLevels,
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Day View ---
  Widget _buildDayView(
    List<ExternalCalendarEvent> events,
    List<TaskItem> tasks,
    int totalLevels,
    double pad,
  ) {
    final dayEvents = events.where((e) => _isSameDay(e.startTime.toLocal(), _selectedDay)).toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    final dayTasks = tasks.where((t) => _isSameDay(t.dueDate!.toLocal(), _selectedDay)).toList()
      ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
    final isToday = _isSameDay(_selectedDay, DateTime.now());

    return ListView(
      padding: EdgeInsets.fromLTRB(pad, 14, pad, 96),
      children: [
        _buildSelectedDayPanel(dayEvents, dayTasks, totalLevels),
        const SizedBox(height: 16),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: SizedBox(
            height: (_endHour - _startHour + 1) * _hourHeight,
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Column(
                    children: [
                      for (int h = _startHour; h <= _endHour; h++)
                        SizedBox(
                          height: _hourHeight,
                          child: Align(
                            alignment: Alignment.topRight,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8, top: 4),
                              child: Text(
                                '${h.toString().padLeft(2, '0')}:00',
                                style: AppTheme.mono(10, color: AppColors.textMuted),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: _buildTimelineColumn(
                    day: _selectedDay,
                    isToday: isToday,
                    events: dayEvents,
                    tasks: dayTasks,
                    totalLevels: totalLevels,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTimelineColumn({
    required DateTime day,
    required bool isToday,
    required List<ExternalCalendarEvent> events,
    required List<TaskItem> tasks,
    required int totalLevels,
  }) {
    final now = DateTime.now();
    final nowOffset = ((now.hour - _startHour) + now.minute / 60.0) * _hourHeight;
    final totalHeight = (_endHour - _startHour + 1) * _hourHeight;

    return Container(
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: AppColors.border)),
      ),
      child: Stack(
        children: [
          // Clickable hour slots
          Column(
            children: [
              for (int h = _startHour; h <= _endHour; h++)
                InkWell(
                  onTap: () => _openNewTaskForDate(day, hour: h),
                  child: Container(
                    height: _hourHeight,
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: AppColors.border, width: 0.5)),
                    ),
                  ),
                ),
            ],
          ),

          // Synced external calendar events
          ...events.map((ev) {
            final start = ev.startTime.toLocal();
            final end = ev.endTime.toLocal();
            final top = (((start.hour - _startHour) + start.minute / 60.0) * _hourHeight)
                .clamp(0.0, totalHeight - 28);
            final durationMins = end.difference(start).inMinutes.clamp(30, 360);
            final height = (durationMins / 60.0 * _hourHeight).clamp(26.0, totalHeight - top);
            final color = _eventColor(ev.source);

            return Positioned(
              top: top,
              left: 3,
              right: 3,
              height: height,
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => _openEventAsTask(ev),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: color.withValues(alpha: 0.55)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        ev.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (height >= 36)
                        Text(
                          DateFormat('HH:mm').format(start),
                          style: AppTheme.mono(10, color: AppColors.textSecondary),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }),

          // Tasker due-date pills
          ...tasks.map((task) {
            final due = task.dueDate!.toLocal();
            final top = (((due.hour - _startHour) + due.minute / 60.0) * _hourHeight)
                .clamp(0.0, totalHeight - 24);
            final color = task.isOverdue
                ? AppColors.overdue
                : AppColors.forPriorityLevel(task.effectiveImportance, totalLevels: totalLevels);

            return Positioned(
              top: top,
              left: 4,
              right: 4,
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => _openEditTask(task),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLight,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: color.withValues(alpha: 0.7)),
                  ),
                  child: Row(
                    children: [
                      _dot(color),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: AppColors.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),

          // Live current-time hairline
          if (isToday && nowOffset >= 0 && nowOffset <= totalHeight)
            Positioned(
              top: nowOffset,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(color: AppColors.overdue, shape: BoxShape.circle),
                    ),
                    Expanded(child: Container(height: 1.5, color: AppColors.overdue)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectedDayPanel(
    List<ExternalCalendarEvent> dayEvents,
    List<TaskItem> dayTasks,
    int totalLevels,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                DateFormat('EEEE, MMM d').format(_selectedDay),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _openNewTaskForDate(_selectedDay),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Add task'),
              ),
            ],
          ),
          if (dayEvents.isEmpty && dayTasks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No events or tasks scheduled for this day.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
            )
          else ...[
            const SizedBox(height: 8),
            ...dayEvents.map((ev) {
              final color = _eventColor(ev.source);
              return ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                onTap: () => _openEventAsTask(ev),
                leading: _dot(color, size: 9),
                title: Text(
                  ev.title,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  '${DateFormat('h:mm a').format(ev.startTime.toLocal())} – ${DateFormat('h:mm a').format(ev.endTime.toLocal())}${ev.calendarName != null && ev.calendarName!.isNotEmpty ? ' • ${ev.calendarName}' : ''}',
                  style: AppTheme.mono(11, color: AppColors.textMuted),
                ),
                trailing: ev.hasLinkedTask
                    ? const Icon(Icons.task_alt, size: 16, color: AppColors.inProgress)
                    : const Icon(Icons.add_task, size: 16, color: AppColors.textSecondary),
              );
            }),
            ...dayTasks.map((task) {
              final color = task.isOverdue
                  ? AppColors.overdue
                  : AppColors.forPriorityLevel(task.effectiveImportance, totalLevels: totalLevels);
              return ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                onTap: () => _openEditTask(task),
                leading: Icon(Icons.check_circle_outline, size: 16, color: color),
                title: Text(
                  task.title,
                  style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  'Due ${DateFormat('h:mm a').format(task.dueDate!.toLocal())}',
                  style: AppTheme.mono(11, color: task.isOverdue ? AppColors.overdue : AppColors.textMuted),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Color _eventColor(String source) =>
      source == 'google' ? AppColors.primary : AppColors.level1;

  Widget _dot(Color color, {double size = 6}) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );

  Widget _miniPill(String text, Color color) => Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10, color: AppColors.textPrimary),
        ),
      );
}
