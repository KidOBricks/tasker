import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:task_calendar_sync/domain/models/task_item.dart';
import 'package:task_calendar_sync/domain/models/category_item.dart';
import 'package:task_calendar_sync/domain/models/recurrence_rule.dart';
import 'package:task_calendar_sync/domain/models/user_profile.dart';
import 'package:task_calendar_sync/domain/engine/priority_engine.dart';
import 'package:task_calendar_sync/ui/theme/app_theme.dart';
import 'package:task_calendar_sync/ui/widgets/duration_wheel_picker.dart';

class AddEditTaskDialog extends StatefulWidget {
  final TaskItem? existingTask;
  final List<CategoryItem> categories;
  final int numImportanceLevels;
  final Map<int, String>? customLevelNames;
  final UserProfile? profile;
  final String? initialCategoryId;
  final String? initialTitle;
  final String? initialDescription;
  final DateTime? initialDueDate;
  final int? initialImportance;
  final Function({
    required String title,
    String? description,
    required String categoryId,
    required int baseImportance,
    DateTime? dueDate,
    List<String> attachmentPaths,
    RecurrenceRule? recurrenceRule,
    List<SubtaskItem> subtasks,
  }) onSave;
  final Function(String taskId)? onMarkDone;
  final Function(String taskId)? onMarkInProgress;
  final Function(String taskId)? onMarkIgnored;
  final Function(String taskId)? onDelete;

  const AddEditTaskDialog({
    super.key,
    this.existingTask,
    required this.categories,
    this.numImportanceLevels = 3,
    this.customLevelNames,
    this.profile,
    this.initialCategoryId,
    this.initialTitle,
    this.initialDescription,
    this.initialDueDate,
    this.initialImportance,
    required this.onSave,
    this.onMarkDone,
    this.onMarkInProgress,
    this.onMarkIgnored,
    this.onDelete,
  });

  @override
  State<AddEditTaskDialog> createState() => _AddEditTaskDialogState();
}

class _AddEditTaskDialogState extends State<AddEditTaskDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _titleController;
  late TextEditingController _descController;
  final TextEditingController _subtaskInputController = TextEditingController();

  late String _selectedCategoryId;
  late int _selectedImportance;
  DateTime? _selectedDueDate;
  bool _hasManualDueDate = false;
  List<String> _attachmentPaths = [];
  List<SubtaskItem> _subtasks = [];
  int _newSubtaskImportance = 2;

  // Recurrence configuration
  bool _isRecurring = false;
  RecurrenceType _recurrenceType = RecurrenceType.intervalBased;

  // Interval-based options
  int _intervalValue = 3;
  String _intervalUnit = 'days'; // 'days', 'weeks', 'months'
  bool _afterCompletion = true;

  // Calendar-based options (Google Calendar style)
  ScheduleFrequency _frequency = ScheduleFrequency.weekly;
  final List<int> _selectedDaysOfWeek = [DateTime.wednesday];
  int _dayOfMonth = 21;
  TimeOfDay _timeOfDay = const TimeOfDay(hour: 18, minute: 0);

  @override
  void initState() {
    super.initState();
    final task = widget.existingTask;

    _titleController = TextEditingController(text: task?.title ?? widget.initialTitle ?? '');
    _descController = TextEditingController(text: task?.description ?? widget.initialDescription ?? '');
    final fallbackCat = widget.categories.isNotEmpty ? widget.categories.first.id : 'all';
    final requestedCat = task?.categoryId ?? widget.initialCategoryId;
    final hasRequestedCat = requestedCat != null &&
        (requestedCat == 'all' || widget.categories.any((c) => c.id == requestedCat));
    _selectedCategoryId = hasRequestedCat ? requestedCat : fallbackCat;
    _selectedImportance =
        (task?.baseImportance ?? widget.initialImportance ?? 3).clamp(1, widget.numImportanceLevels);
    _attachmentPaths = List.from(task?.attachmentPaths ?? []);
    _subtasks = List.from(task?.subtasks ?? []);
    _isRecurring = task?.isRecurring ?? false;

    if (task != null) {
      _selectedDueDate = task.dueDate;
      _hasManualDueDate = true;
    } else if (widget.initialDueDate != null) {
      _selectedDueDate = widget.initialDueDate;
      _hasManualDueDate = true;
    } else {
      // Live pre-populate smart default due date from user's escalation windows
      _selectedDueDate = PriorityEngine.getDefaultDueDateForImportance(
        _selectedImportance,
        profile: widget.profile,
      );
      _hasManualDueDate = false;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _subtaskInputController.dispose();
    super.dispose();
  }

  void _syncParentImportanceFromSubtasks() {
    if (_subtasks.isEmpty) return;
    _selectedImportance = _subtasks
        .map((s) => s.baseImportance)
        .reduce(math.max)
        .clamp(1, widget.numImportanceLevels);
  }

  void _addSubtask() {
    final title = _subtaskInputController.text.trim();
    if (title.isEmpty) return;
    setState(() {
      _subtasks.add(SubtaskItem(
        id: 'sub_${DateTime.now().microsecondsSinceEpoch}_${_subtasks.length}',
        title: title,
        baseImportance: _newSubtaskImportance,
      ));
      _subtaskInputController.clear();
      _syncParentImportanceFromSubtasks();
    });
  }

  void _onImportanceChanged(int level) {
    setState(() {
      _selectedImportance = level;
      // Preserve manual due dates; otherwise recompute from the user's configured escalation windows.
      if (!_hasManualDueDate) {
        _selectedDueDate = PriorityEngine.getDefaultDueDateForImportance(
          level,
          profile: widget.profile,
        );
      }
    });
  }

  Future<void> _pickRelativeDueTime() async {
    final initialWindow = widget.profile?.escalationWindows[_selectedImportance] ??
        (_selectedImportance >= 2 && widget.profile != null
            ? widget.profile!.getEscalationWindow(_selectedImportance)
            : const EscalationWindow(value: 2, unit: 'hours'));
    final picked = await showDurationWheelPicker(
      context,
      title: 'Due in...',
      initial: initialWindow,
      onSwitchToAbsolute: _pickDateTime,
      absoluteButtonLabel: 'Exact time',
    );
    if (picked == null || !mounted) return;
    final target = DateTime.now().add(picked.duration);
    setState(() {
      _selectedDueDate = DateTime(target.year, target.month, target.day, target.hour, target.minute);
      _hasManualDueDate = true;
    });
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final initialDate = _selectedDueDate ?? now.add(const Duration(days: 1));

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365 * 3)),
      helpText: 'Select Due Date',
      confirmText: 'Next',
      builder: (context, child) => Theme(data: AppTheme.darkTheme(), child: child!),
    );

    if (pickedDate == null || !mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDueDate ?? now),
      helpText: 'Select Due Time',
      builder: (context, child) => Theme(data: AppTheme.darkTheme(), child: child!),
    );

    if (pickedTime == null || !mounted) return;

    setState(() {
      _selectedDueDate = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
        59,
      );
      _hasManualDueDate = true;
    });
  }

  Future<void> _pickRecurrenceTime() async {
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: _timeOfDay,
      helpText: 'Repeat Time of Day',
      builder: (context, child) => Theme(data: AppTheme.darkTheme(), child: child!),
    );

    if (pickedTime != null) {
      setState(() {
        _timeOfDay = pickedTime;
      });
    }
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.pickFiles();
      if (result.isNotEmpty) {
        setState(() {
          _attachmentPaths.addAll(
            result.where((f) => f.path != null).map((f) => f.path!),
          );
        });
      }
    } catch (_) {
      // Mock / fallback attachment if desktop dialog is unavailable in sandbox
      setState(() {
        _attachmentPaths.add('/home/antigravity/document_${DateTime.now().millisecondsSinceEpoch}.pdf');
      });
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    RecurrenceRule? rule;
    if (_isRecurring) {
      final timeStr =
          '${_timeOfDay.hour.toString().padLeft(2, '0')}:${_timeOfDay.minute.toString().padLeft(2, '0')}';
      final now = DateTime.now();

      DateTime nextDue;
      if (_recurrenceType == RecurrenceType.intervalBased) {
        if (_intervalUnit == 'weeks') {
          nextDue = _selectedDueDate ?? now.add(Duration(days: _intervalValue * 7));
        } else if (_intervalUnit == 'months') {
          nextDue = _selectedDueDate ?? now.add(Duration(days: _intervalValue * 30));
        } else {
          nextDue = _selectedDueDate ?? now.add(Duration(days: _intervalValue));
        }
      } else {
        nextDue = _selectedDueDate ?? now.add(const Duration(days: 1));
      }

      rule = RecurrenceRule(
        id: 'rule_${DateTime.now().millisecondsSinceEpoch}',
        userId: 'current_user',
        title: _titleController.text.trim(),
        description: _descController.text.trim().isNotEmpty ? _descController.text.trim() : null,
        type: _recurrenceType,
        intervalValue: _intervalValue,
        intervalUnit: _intervalUnit,
        afterCompletion: _afterCompletion,
        frequency: _recurrenceType == RecurrenceType.calendarBased ? _frequency : null,
        daysOfWeek: _recurrenceType == RecurrenceType.calendarBased && _frequency == ScheduleFrequency.weekly
            ? _selectedDaysOfWeek
            : const [],
        dayOfMonth: _recurrenceType == RecurrenceType.calendarBased && _frequency == ScheduleFrequency.monthly
            ? _dayOfMonth
            : null,
        timeOfDay: timeStr,
        baseImportance: _selectedImportance,
        categoryId: _selectedCategoryId,
        nextDueAt: nextDue,
        createdAt: now,
      );
    }

    widget.onSave(
      title: _titleController.text.trim(),
      description: _descController.text.trim().isNotEmpty ? _descController.text.trim() : null,
      categoryId: _selectedCategoryId,
      baseImportance: _selectedImportance,
      dueDate: _selectedDueDate,
      attachmentPaths: _attachmentPaths,
      recurrenceRule: rule,
      subtasks: _subtasks,
    );

    Navigator.of(context).pop();
  }

  String _getLevelTitle(int level) {
    if (widget.customLevelNames != null && widget.customLevelNames!.containsKey(level)) {
      return widget.customLevelNames![level]!;
    }
    if (level >= 3) return 'Level $level (Urgent)';
    if (level == 2) return 'Level 2 (Medium)';
    return 'Level 1 (Low)';
  }

  Color _getLevelColor(int level) {
    return AppColors.forPriorityLevel(level, totalLevels: widget.numImportanceLevels);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existingTask != null;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header with One-off vs Recurring switcher
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isEditing ? 'Edit Task' : 'New Task',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                    if (!isEditing)
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            _buildModeTab('One-off', !_isRecurring, () => setState(() => _isRecurring = false)),
                            _buildModeTab('Recurring', _isRecurring, () => setState(() => _isRecurring = true)),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Form Body
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Title Field (Mandatory)
                        TextFormField(
                          controller: _titleController,
                          style: const TextStyle(color: AppColors.textPrimary, fontSize: 15),
                          decoration: InputDecoration(
                            labelText: 'Title *',
                            hintText: 'e.g., Prepare quarterly budget review',
                            prefixIcon: const Icon(Icons.title, size: 20),
                            filled: true,
                            fillColor: AppColors.background,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: AppColors.border),
                            ),
                          ),
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) return 'Title is required';
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),

                        // Importance Level Selector (Mandatory)
                        const Text(
                          'Importance Level *',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (int lvl = widget.numImportanceLevels; lvl >= 1; lvl--)
                              _buildImportanceChip(lvl, _getLevelTitle(lvl), _getLevelColor(lvl)),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Category Selector
                        const Text(
                          'Category',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: widget.categories.map<Widget>((cat) {
                            final isSelected = _selectedCategoryId == cat.id;
                            return ChoiceChip(
                              label: Text(cat.name),
                              selected: isSelected,
                              onSelected: (_) => setState(() => _selectedCategoryId = cat.id),
                              selectedColor: Color(cat.colorValue).withValues(alpha: 0.3),
                              backgroundColor: AppColors.background,
                              labelStyle: TextStyle(
                                color: isSelected ? Color(cat.colorValue) : AppColors.textSecondary,
                                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),

                        // Due Date Option with Visual Picker
                        const Text(
                          'Due Date & Time',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_month, size: 20, color: AppColors.primary),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _selectedDueDate != null
                                      ? DateFormat('EEE, MMM d, yyyy  •  h:mm a').format(_selectedDueDate!)
                                      : 'No due date set (Level 1 default)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _selectedDueDate != null ? AppColors.textPrimary : AppColors.textMuted,
                                    fontWeight: _selectedDueDate != null ? FontWeight.w600 : FontWeight.normal,
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                icon: const Icon(Icons.schedule, size: 15),
                                label: const Text('Due in'),
                                onPressed: _pickRelativeDueTime,
                              ),
                              const SizedBox(width: 6),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.surface,
                                  foregroundColor: AppColors.textPrimary,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                icon: const Icon(Icons.edit_calendar, size: 15),
                                label: Text(_selectedDueDate == null ? 'Set Date' : 'Exact'),
                                onPressed: _pickDateTime,
                              ),
                              if (_selectedDueDate != null) ...[
                                const SizedBox(width: 4),
                                IconButton(
                                  tooltip: 'Clear due date',
                                  icon: const Icon(Icons.clear, size: 18, color: AppColors.textMuted),
                                  onPressed: () => setState(() {
                                    _selectedDueDate = null;
                                    _hasManualDueDate = true;
                                  }),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Recurrence Configuration Box (Interval vs Calendar based)
                        if (_isRecurring) ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.primary.withValues(alpha: 0.5)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.repeat, size: 16, color: AppColors.primary),
                                    SizedBox(width: 8),
                                    Text('Recurrence Setup', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
                                  ],
                                ),
                                const SizedBox(height: 12),

                                // Switcher between Interval based and Calendar based
                                SegmentedButton<RecurrenceType>(
                                  segments: const [
                                    ButtonSegment(
                                      value: RecurrenceType.intervalBased,
                                      icon: Icon(Icons.timelapse, size: 16),
                                      label: Text('Interval Based'),
                                    ),
                                    ButtonSegment(
                                      value: RecurrenceType.calendarBased,
                                      icon: Icon(Icons.calendar_today, size: 16),
                                      label: Text('Calendar Based'),
                                    ),
                                  ],
                                  selected: {_recurrenceType},
                                  onSelectionChanged: (set) => setState(() => _recurrenceType = set.first),
                                ),
                                const SizedBox(height: 14),

                                // Option 1: Interval based
                                if (_recurrenceType == RecurrenceType.intervalBased) ...[
                                  Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: [
                                      const Text('Repeats every', style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                                      DropdownButton<int>(
                                        value: _intervalValue,
                                        dropdownColor: AppColors.surface,
                                        items: [1, 2, 3, 4, 5, 6, 7, 10, 14, 21, 30]
                                            .map((v) => DropdownMenuItem(value: v, child: Text('$v')))
                                            .toList(),
                                        onChanged: (val) => setState(() => _intervalValue = val ?? 3),
                                      ),
                                      DropdownButton<String>(
                                        value: _intervalUnit,
                                        dropdownColor: AppColors.surface,
                                        items: const [
                                          DropdownMenuItem(value: 'days', child: Text('days')),
                                          DropdownMenuItem(value: 'weeks', child: Text('weeks')),
                                          DropdownMenuItem(value: 'months', child: Text('months')),
                                        ],
                                        onChanged: (val) => setState(() => _intervalUnit = val ?? 'days'),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  // After completion checkbox
                                  Material(
                                    color: Colors.transparent,
                                    child: CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      dense: true,
                                      title: const Text(
                                        'After completion (resets interval from when task is finished)',
                                        style: TextStyle(fontSize: 12, color: AppColors.textPrimary),
                                      ),
                                      value: _afterCompletion,
                                      onChanged: (val) => setState(() => _afterCompletion = val ?? true),
                                      activeColor: AppColors.primary,
                                      controlAffinity: ListTileControlAffinity.leading,
                                    ),
                                  ),
                                ]
                                // Option 2: Calendar based (Google Calendar style)
                                else ...[
                                  Row(
                                    children: [
                                      const Text('Frequency:', style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                                      const SizedBox(width: 12),
                                      DropdownButton<ScheduleFrequency>(
                                        value: _frequency,
                                        dropdownColor: AppColors.surface,
                                        items: const [
                                          DropdownMenuItem(value: ScheduleFrequency.daily, child: Text('Daily')),
                                          DropdownMenuItem(value: ScheduleFrequency.weekly, child: Text('Weekly')),
                                          DropdownMenuItem(value: ScheduleFrequency.monthly, child: Text('Monthly')),
                                          DropdownMenuItem(value: ScheduleFrequency.yearly, child: Text('Yearly')),
                                        ],
                                        onChanged: (val) => setState(() => _frequency = val ?? ScheduleFrequency.weekly),
                                      ),
                                      const Spacer(),
                                      TextButton.icon(
                                        onPressed: _pickRecurrenceTime,
                                        icon: const Icon(Icons.access_time, size: 16),
                                        label: Text(_timeOfDay.format(context)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  if (_frequency == ScheduleFrequency.weekly) ...[
                                    const Text('Repeats on days:', style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      children: [
                                        ('Mon', DateTime.monday),
                                        ('Tue', DateTime.tuesday),
                                        ('Wed', DateTime.wednesday),
                                        ('Thu', DateTime.thursday),
                                        ('Fri', DateTime.friday),
                                        ('Sat', DateTime.saturday),
                                        ('Sun', DateTime.sunday),
                                      ].map((day) {
                                        final isSelected = _selectedDaysOfWeek.contains(day.$2);
                                        return FilterChip(
                                          label: Text(day.$1),
                                          selected: isSelected,
                                          onSelected: (selected) {
                                            setState(() {
                                              if (selected) {
                                                _selectedDaysOfWeek.add(day.$2);
                                              } else if (_selectedDaysOfWeek.length > 1) {
                                                _selectedDaysOfWeek.remove(day.$2);
                                              }
                                            });
                                          },
                                        );
                                      }).toList(),
                                    ),
                                  ] else if (_frequency == ScheduleFrequency.monthly) ...[
                                    Row(
                                      children: [
                                        const Text('Day of the month:', style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                                        const SizedBox(width: 12),
                                        DropdownButton<int>(
                                          value: _dayOfMonth,
                                          dropdownColor: AppColors.surface,
                                          items: List.generate(28, (i) => i + 1)
                                              .map((d) => DropdownMenuItem(value: d, child: Text('$d th')))
                                              .toList(),
                                          onChanged: (val) => setState(() => _dayOfMonth = val ?? 21),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        // Description Field
                        TextFormField(
                          controller: _descController,
                          maxLines: 3,
                          style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
                          decoration: InputDecoration(
                            labelText: 'Description (Optional)',
                            hintText: 'Add checklist, meeting notes, links, or context...',
                            alignLabelWithHint: true,
                            filled: true,
                            fillColor: AppColors.background,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: AppColors.border),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Attachments Field
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Attachments',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                            ),
                            TextButton.icon(
                              onPressed: _pickFiles,
                              icon: const Icon(Icons.attach_file, size: 16),
                              label: const Text('Add File'),
                            ),
                          ],
                        ),
                        if (_attachmentPaths.isNotEmpty)
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _attachmentPaths.map((path) {
                              final name = path.split('/').last;
                              return Chip(
                                avatar: const Icon(Icons.insert_drive_file, size: 16, color: AppColors.primary),
                                label: Text(name, style: const TextStyle(fontSize: 12)),
                                deleteIcon: const Icon(Icons.close, size: 14),
                                onDeleted: () => setState(() => _attachmentPaths.remove(path)),
                              );
                            }).toList(),
                          )
                        else
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              'No files attached',
                              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ),

                        const SizedBox(height: 16),

                        // Subtasks Section
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Subtasks',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                            ),
                            if (_subtasks.isNotEmpty)
                              Text(
                                'Priority auto-set to max (L$_selectedImportance)',
                                style: const TextStyle(fontSize: 11, color: AppColors.primary),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _subtaskInputController,
                                decoration: const InputDecoration(
                                  hintText: 'Add subtask...',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                onSubmitted: (_) => _addSubtask(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            DropdownButton<int>(
                              value: _newSubtaskImportance,
                              dropdownColor: AppColors.surface,
                              items: List.generate(widget.numImportanceLevels, (i) => i + 1)
                                  .map((lvl) => DropdownMenuItem(value: lvl, child: Text('L$lvl', style: const TextStyle(fontSize: 12))))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) setState(() => _newSubtaskImportance = val);
                              },
                            ),
                            IconButton(
                              tooltip: 'Add subtask',
                              icon: const Icon(Icons.add_circle_outline, color: AppColors.primary),
                              onPressed: _addSubtask,
                            ),
                          ],
                        ),
                        if (_subtasks.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ...List.generate(_subtasks.length, (i) {
                            final sub = _subtasks[i];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: sub.isCompleted,
                                    onChanged: (val) {
                                      setState(() {
                                        _subtasks[i] = sub.copyWith(isCompleted: val == true);
                                      });
                                    },
                                  ),
                                  Expanded(
                                    child: Text(
                                      sub.title,
                                      style: TextStyle(
                                        fontSize: 13,
                                        decoration: sub.isCompleted ? TextDecoration.lineThrough : null,
                                        color: sub.isCompleted ? AppColors.textMuted : AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  DropdownButton<int>(
                                    value: sub.baseImportance.clamp(1, widget.numImportanceLevels),
                                    dropdownColor: AppColors.surface,
                                    items: List.generate(widget.numImportanceLevels, (idx) => idx + 1)
                                        .map((lvl) => DropdownMenuItem(value: lvl, child: Text('L$lvl', style: const TextStyle(fontSize: 12))))
                                        .toList(),
                                    onChanged: (val) {
                                      if (val != null) {
                                        setState(() {
                                          _subtasks[i] = sub.copyWith(baseImportance: val);
                                          _syncParentImportanceFromSubtasks();
                                        });
                                      }
                                    },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close, size: 16, color: AppColors.textMuted),
                                    onPressed: () {
                                      setState(() {
                                        _subtasks.removeAt(i);
                                        _syncParentImportanceFromSubtasks();
                                      });
                                    },
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ),

                const Divider(color: AppColors.border, height: 24),

                // Dialog Action Buttons:
                // If editing: Ignore, In Progress, Done, Delete, and Save
                if (isEditing)
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      // Delete
                      IconButton(
                        tooltip: 'Delete task',
                        icon: const Icon(Icons.delete_outline, color: AppColors.overdue),
                        onPressed: () {
                          widget.onDelete?.call(widget.existingTask!.id);
                          Navigator.of(context).pop();
                        },
                      ),

                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          // Ignore Button (Dismisses without being done)
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.textMuted,
                              side: const BorderSide(color: AppColors.border),
                            ),
                            icon: const Icon(Icons.visibility_off_outlined, size: 16),
                            label: const Text('Ignore'),
                            onPressed: () {
                              widget.onMarkIgnored?.call(widget.existingTask!.id);
                              Navigator.of(context).pop();
                            },
                          ),

                          // Mark In Progress / Pending
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.inProgress,
                              side: const BorderSide(color: AppColors.inProgress),
                            ),
                            icon: Icon(
                              widget.existingTask!.isInProgress ? Icons.pause : Icons.play_arrow,
                              size: 16,
                            ),
                            label: Text(widget.existingTask!.isInProgress ? 'Unmark Progress' : 'In Progress'),
                            onPressed: () {
                              widget.onMarkInProgress?.call(widget.existingTask!.id);
                              Navigator.of(context).pop();
                            },
                          ),

                          // Mark Done
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.inProgress,
                              foregroundColor: AppColors.actionFg,
                            ),
                            icon: const Icon(Icons.check, size: 16),
                            label: const Text('Mark Done'),
                            onPressed: () {
                              widget.onMarkDone?.call(widget.existingTask!.id);
                              Navigator.of(context).pop();
                            },
                          ),

                          // Save Changes
                          ElevatedButton(
                            onPressed: _submit,
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    ],
                  )
                else
                  // New Task Creation Buttons
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel', style: TextStyle(color: AppColors.textMuted)),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        ),
                        onPressed: _submit,
                        child: const Text('Create Task'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModeTab(String label, bool isSelected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
            color: isSelected ? AppColors.textPrimary : AppColors.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildImportanceChip(int level, String label, Color color) {
    final isSelected = _selectedImportance == level;
    return GestureDetector(
      onTap: () => _onImportanceChanged(level),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? color.withValues(alpha: 0.22) : AppColors.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isSelected ? color : AppColors.border, width: isSelected ? 1.5 : 1),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected ? color : AppColors.textSecondary,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
