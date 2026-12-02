import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

const int _jobObjectExtendedLimitInformationClass = 9;
const int _jobObjectLimitKillOnJobClose = 0x00002000;
const int _processSetQuota = 0x0100;
const int _processTerminate = 0x0001;
const int _processQueryLimitedInformation = 0x1000;
const int _stillActive = 259;
const int _errorAccessDenied = 5;
const int _errorInvalidParameter = 87;

/// Win32 `JOBOBJECT_BASIC_LIMIT_INFORMATION` (64 bytes on 64-bit Windows, natural 8-byte alignment; NO `@Packed`) ([D-016]).
final class JobObjectBasicLimitInformation extends Struct {
  @Int64()
  external int perProcessUserTimeLimit;

  @Int64()
  external int perJobUserTimeLimit;

  /// Byte offset 16: `LimitFlags` (`0x00002000` = `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`).
  @Uint32()
  external int limitFlags;

  @UintPtr()
  external int minimumWorkingSetSize;

  @UintPtr()
  external int maximumWorkingSetSize;

  @Uint32()
  external int activeProcessLimit;

  @UintPtr()
  external int affinity;

  @Uint32()
  external int priorityClass;

  @Uint32()
  external int schedulingClass;
}

/// Win32 `IO_COUNTERS` (48 bytes on 64-bit Windows) ([D-016]).
final class IoCounters extends Struct {
  @Uint64()
  external int readOperationCount;

  @Uint64()
  external int writeOperationCount;

  @Uint64()
  external int otherOperationCount;

  @Uint64()
  external int readTransferCount;

  @Uint64()
  external int writeTransferCount;

  @Uint64()
  external int otherTransferCount;
}

/// Win32 `JOBOBJECT_EXTENDED_LIMIT_INFORMATION` (exact 144 bytes on 64-bit Windows; NO `@Packed`) ([D-016]).
final class JobObjectExtendedLimitInformation extends Struct {
  external JobObjectBasicLimitInformation basicLimitInformation;
  external IoCounters ioInfo;

  @UintPtr()
  external int processMemoryLimit;

  @UintPtr()
  external int jobMemoryLimit;

  @UintPtr()
  external int peakProcessMemoryUsed;

  @UintPtr()
  external int peakJobMemoryUsed;
}

typedef CreateJobObjectNative = IntPtr Function(
  Pointer<Void> lpJobAttributes,
  Pointer<Void> lpName,
);
typedef CreateJobObjectDart = int Function(
  Pointer<Void> lpJobAttributes,
  Pointer<Void> lpName,
);

typedef SetInformationJobObjectNative = Int32 Function(
  IntPtr hJob,
  Int32 jobObjectInfoClass,
  Pointer<Void> lpJobObjectInfo,
  Uint32 cbJobObjectInfoLength,
);
typedef SetInformationJobObjectDart = int Function(
  int hJob,
  int jobObjectInfoClass,
  Pointer<Void> lpJobObjectInfo,
  int cbJobObjectInfoLength,
);

typedef OpenProcessNative = IntPtr Function(
  Uint32 dwDesiredAccess,
  Int32 bInheritHandle,
  Uint32 dwProcessId,
);
typedef OpenProcessDart = int Function(
  int dwDesiredAccess,
  int bInheritHandle,
  int dwProcessId,
);

typedef AssignProcessToJobObjectNative = Int32 Function(
  IntPtr hJob,
  IntPtr hProcess,
);
typedef AssignProcessToJobObjectDart = int Function(
  int hJob,
  int hProcess,
);

typedef TerminateJobObjectNative = Int32 Function(
  IntPtr hJob,
  Uint32 uExitCode,
);
typedef TerminateJobObjectDart = int Function(
  int hJob,
  int uExitCode,
);

typedef GetExitCodeProcessNative = Int32 Function(
  IntPtr hProcess,
  Pointer<Uint32> lpExitCode,
);
typedef GetExitCodeProcessDart = int Function(
  int hProcess,
  Pointer<Uint32> lpExitCode,
);

typedef CloseHandleNative = Int32 Function(IntPtr hObject);
typedef CloseHandleDart = int Function(int hObject);

typedef GetLastErrorNative = Uint32 Function();
typedef GetLastErrorDart = int Function();

/// Minimal `kernel32.dll` FFI bindings for Job Object lifecycle and OS PID liveness checks ([D-016]).
final class Win32Kernel32 {
  Win32Kernel32() : _lib = DynamicLibrary.open('kernel32.dll') {
    createJobObjectW =
        _lib.lookupFunction<CreateJobObjectNative, CreateJobObjectDart>(
      'CreateJobObjectW',
    );
    setInformationJobObject = _lib.lookupFunction<
        SetInformationJobObjectNative, SetInformationJobObjectDart>(
      'SetInformationJobObject',
    );
    openProcess = _lib.lookupFunction<OpenProcessNative, OpenProcessDart>(
      'OpenProcess',
    );
    assignProcessToJobObject = _lib.lookupFunction<
        AssignProcessToJobObjectNative, AssignProcessToJobObjectDart>(
      'AssignProcessToJobObject',
    );
    terminateJobObject = _lib
        .lookupFunction<TerminateJobObjectNative, TerminateJobObjectDart>(
      'TerminateJobObject',
    );
    getExitCodeProcess = _lib
        .lookupFunction<GetExitCodeProcessNative, GetExitCodeProcessDart>(
      'GetExitCodeProcess',
    );
    closeHandle = _lib.lookupFunction<CloseHandleNative, CloseHandleDart>(
      'CloseHandle',
    );
    getLastError = _lib.lookupFunction<GetLastErrorNative, GetLastErrorDart>(
      'GetLastError',
    );
  }

  final DynamicLibrary _lib;
  late final CreateJobObjectDart createJobObjectW;
  late final SetInformationJobObjectDart setInformationJobObject;
  late final OpenProcessDart openProcess;
  late final AssignProcessToJobObjectDart assignProcessToJobObject;
  late final TerminateJobObjectDart terminateJobObject;
  late final GetExitCodeProcessDart getExitCodeProcess;
  late final CloseHandleDart closeHandle;
  late final GetLastErrorDart getLastError;

  /// Returns true if OS process [pid] is currently alive (`STILL_ACTIVE`).
  bool isProcessAlive(int pid) {
    if (pid <= 0) {
      return false;
    }
    final hProc = openProcess(_processQueryLimitedInformation, 0, pid);
    if (hProc == 0) {
      return false;
    }
    final exitCodePtr = calloc<Uint32>();
    try {
      final ok = getExitCodeProcess(hProc, exitCodePtr);
      if (ok == 0) {
        return false;
      }
      return exitCodePtr.value == _stillActive;
    } finally {
      calloc.free(exitCodePtr);
      closeHandle(hProc);
    }
  }
}

/// Exception thrown by [Win32JobObject] when a Win32 Job Object FFI operation fails ([D-1209]).
class Win32JobObjectException implements Exception {
  const Win32JobObjectException({
    required this.operation,
    required this.win32ErrorCode,
    required this.message,
  });

  /// Machine-readable operation / failure reason identifier
  /// (e.g. `JOB_STRUCT_SIZE_MISMATCH`, `JOB_LIMIT_OFFSET_MISMATCH`,
  /// `CREATE_JOB_OBJECT_FAILED`, `SET_JOB_INFO_FAILED`, `OPEN_PROCESS_FAILED`,
  /// `ASSIGN_JOB_OBJECT_FAILED`).
  final String operation;
  final int win32ErrorCode;
  final String message;

  @override
  String toString() =>
      'Win32JobObjectException($operation, err=$win32ErrorCode): $message';
}

/// Lifecycle wrapper around a Win32 Job Object configured with `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` ([D-016], [D-1209]).
final class Win32JobObject {
  Win32JobObject._(this._kernel32, this._hJob);

  static const int jobExtendedLimitInfoStructBytes = 144;
  static const int jobLimitFlagsByteOffset = 16;
  static const int killOnJobCloseFlag = _jobObjectLimitKillOnJobClose;

  final Win32Kernel32 _kernel32;
  int _hJob;

  /// Underlying native Win32 Job Object handle (`0` after [close]).
  int get handle => _hJob;

  /// Whether this Job Object handle has been closed.
  bool get isClosed => _hJob == 0;

  /// Creates and configures a Win32 Job Object with `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`
  /// (and never sets `JOB_OBJECT_LIMIT_BREAKAWAY_OK`).
  ///
  /// Throws [Win32JobObjectException] on failure and closes any partially created handle.
  static Win32JobObject create({Win32Kernel32? kernel32}) {
    final extSize = sizeOf<JobObjectExtendedLimitInformation>();
    if (extSize != jobExtendedLimitInfoStructBytes) {
      throw Win32JobObjectException(
        operation: 'JOB_STRUCT_SIZE_MISMATCH',
        win32ErrorCode: 0,
        message:
            'Expected 144-byte JOBOBJECT_EXTENDED_LIMIT_INFORMATION, got $extSize.',
      );
    }

    final k32 = kernel32 ?? Win32Kernel32();
    final infoPtr = calloc<JobObjectExtendedLimitInformation>();
    var hJob = 0;
    try {
      infoPtr.ref.basicLimitInformation.limitFlags = killOnJobCloseFlag;
      final flagsAtOffset16 =
          infoPtr.cast<Uint32>()[jobLimitFlagsByteOffset ~/ 4];
      if (flagsAtOffset16 != killOnJobCloseFlag) {
        throw const Win32JobObjectException(
          operation: 'JOB_LIMIT_OFFSET_MISMATCH',
          win32ErrorCode: 0,
          message: 'LimitFlags alignment check failed at offset 16.',
        );
      }

      hJob = k32.createJobObjectW(nullptr, nullptr);
      if (hJob == 0) {
        final err = k32.getLastError();
        throw Win32JobObjectException(
          operation: 'CREATE_JOB_OBJECT_FAILED',
          win32ErrorCode: err,
          message: 'CreateJobObjectW failed with Win32 error $err.',
        );
      }

      final setOk = k32.setInformationJobObject(
        hJob,
        _jobObjectExtendedLimitInformationClass,
        infoPtr.cast<Void>(),
        extSize,
      );
      if (setOk == 0) {
        final err = k32.getLastError();
        k32.closeHandle(hJob);
        hJob = 0;
        throw Win32JobObjectException(
          operation: 'SET_JOB_INFO_FAILED',
          win32ErrorCode: err,
          message: 'SetInformationJobObject failed with Win32 error $err.',
        );
      }

      return Win32JobObject._(k32, hJob);
    } finally {
      calloc.free(infoPtr);
    }
  }

  /// Assigns [process] to this Job Object, safely handling ultra-fast process exits.
  ///
  /// Returns `true` if assigned, or `false` if the process had already exited
  /// during the assignment race window (Win32 error 5 or 87 with exit within 50ms).
  /// Otherwise kills [process] and throws [Win32JobObjectException].
  Future<bool> assignProcess(Process process) async {
    if (_hJob == 0) {
      throw const Win32JobObjectException(
        operation: 'ASSIGN_JOB_OBJECT_FAILED',
        win32ErrorCode: 0,
        message: 'Cannot assign process to a closed Win32JobObject.',
      );
    }

    final hProc = _kernel32.openProcess(
      _processSetQuota | _processTerminate,
      0,
      process.pid,
    );
    if (hProc == 0) {
      final err = _kernel32.getLastError();
      if (await _didProcessExitImmediately(process, err)) {
        return false;
      }
      process.kill(ProcessSignal.sigkill);
      throw Win32JobObjectException(
        operation: 'OPEN_PROCESS_FAILED',
        win32ErrorCode: err,
        message: 'OpenProcess(pid=${process.pid}) failed with Win32 error $err.',
      );
    }

    final assignOk = _kernel32.assignProcessToJobObject(_hJob, hProc);
    final assignErr = assignOk == 0 ? _kernel32.getLastError() : 0;
    _kernel32.closeHandle(hProc);

    if (assignOk == 0) {
      if (await _didProcessExitImmediately(process, assignErr)) {
        return false;
      }
      process.kill(ProcessSignal.sigkill);
      throw Win32JobObjectException(
        operation: 'ASSIGN_JOB_OBJECT_FAILED',
        win32ErrorCode: assignErr,
        message:
            'AssignProcessToJobObject(pid=${process.pid}) failed with Win32 error $assignErr.',
      );
    }

    return true;
  }

  /// Terminates all processes in the Job Object if the handle is still open.
  void terminate({int exitCode = 137}) {
    if (_hJob != 0) {
      _kernel32.terminateJobObject(_hJob, exitCode);
    }
  }

  /// Idempotently closes the Job Object handle (triggering `KILL_ON_JOB_CLOSE`).
  void close() {
    if (_hJob != 0) {
      final handleToClose = _hJob;
      _hJob = 0;
      _kernel32.closeHandle(handleToClose);
    }
  }

  static Future<bool> _didProcessExitImmediately(
    Process process,
    int win32Error,
  ) async {
    if (win32Error != _errorInvalidParameter &&
        win32Error != _errorAccessDenied) {
      return false;
    }
    try {
      await process.exitCode.timeout(const Duration(milliseconds: 50));
      return true;
    } on TimeoutException {
      return false;
    }
  }
}
