import 'dart:ffi' as ffi;
import 'dart:io';
import 'package:blue_thermal_printer/blue_thermal_printer.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:printing/printing.dart';
import '../providers/preference_provider.dart';

class DrawerKickResult {
  final bool success;
  final String message;

  const DrawerKickResult({required this.success, required this.message});
}

/// Win32 `DOC_INFO_1W` structure for `StartDocPrinterW` (`winspool.drv`).
final class _DocInfo1W extends ffi.Struct {
  external ffi.Pointer<Utf16> pDocName;
  external ffi.Pointer<Utf16> pOutputFile;
  external ffi.Pointer<Utf16> pDatatype;
}

typedef _OpenPrinterWNative = ffi.Int32 Function(
  ffi.Pointer<Utf16> pPrinterName,
  ffi.Pointer<ffi.IntPtr> phPrinter,
  ffi.Pointer<ffi.Void> pDefault,
);
typedef _OpenPrinterWDart = int Function(
  ffi.Pointer<Utf16> pPrinterName,
  ffi.Pointer<ffi.IntPtr> phPrinter,
  ffi.Pointer<ffi.Void> pDefault,
);

typedef _StartDocPrinterWNative = ffi.Uint32 Function(
  ffi.IntPtr hPrinter,
  ffi.Uint32 level,
  ffi.Pointer<_DocInfo1W> pDocInfo,
);
typedef _StartDocPrinterWDart = int Function(
  int hPrinter,
  int level,
  ffi.Pointer<_DocInfo1W> pDocInfo,
);

typedef _PrinterHandleBoolNative = ffi.Int32 Function(ffi.IntPtr hPrinter);
typedef _PrinterHandleBoolDart = int Function(int hPrinter);

typedef _WritePrinterNative = ffi.Int32 Function(
  ffi.IntPtr hPrinter,
  ffi.Pointer<ffi.Uint8> pBuf,
  ffi.Uint32 cbBuf,
  ffi.Pointer<ffi.Uint32> pcWritten,
);
typedef _WritePrinterDart = int Function(
  int hPrinter,
  ffi.Pointer<ffi.Uint8> pBuf,
  int cbBuf,
  ffi.Pointer<ffi.Uint32> pcWritten,
);

typedef _CreateFileWNative = ffi.IntPtr Function(
  ffi.Pointer<Utf16> lpFileName,
  ffi.Uint32 dwDesiredAccess,
  ffi.Uint32 dwShareMode,
  ffi.Pointer<ffi.Void> lpSecurityAttributes,
  ffi.Uint32 dwCreationDisposition,
  ffi.Uint32 dwFlagsAndAttributes,
  ffi.IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  ffi.Pointer<Utf16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  ffi.Pointer<ffi.Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  int hTemplateFile,
);

typedef _BuildCommDcbWNative = ffi.Int32 Function(
  ffi.Pointer<Utf16> lpDef,
  ffi.Pointer<ffi.Uint8> lpDcb,
);
typedef _BuildCommDcbWDart = int Function(
  ffi.Pointer<Utf16> lpDef,
  ffi.Pointer<ffi.Uint8> lpDcb,
);

typedef _SetCommStateNative = ffi.Int32 Function(
  ffi.IntPtr hFile,
  ffi.Pointer<ffi.Uint8> lpDcb,
);
typedef _SetCommStateDart = int Function(
  int hFile,
  ffi.Pointer<ffi.Uint8> lpDcb,
);

typedef _WriteFileNative = ffi.Int32 Function(
  ffi.IntPtr hFile,
  ffi.Pointer<ffi.Uint8> lpBuffer,
  ffi.Uint32 nNumberOfBytesToWrite,
  ffi.Pointer<ffi.Uint32> lpNumberOfBytesWritten,
  ffi.Pointer<ffi.Void> lpOverlapped,
);
typedef _WriteFileDart = int Function(
  int hFile,
  ffi.Pointer<ffi.Uint8> lpBuffer,
  int nNumberOfBytesToWrite,
  ffi.Pointer<ffi.Uint32> lpNumberOfBytesWritten,
  ffi.Pointer<ffi.Void> lpOverlapped,
);

typedef _HandleBoolNative = ffi.Int32 Function(ffi.IntPtr hObject);
typedef _HandleBoolDart = int Function(int hObject);

/// Dedicated service for ejecting/opening the physical cash drawer in Retail POS.
/// Supports:
/// 1. Printer-driven RJ11/RJ12 kick (Epson, Xprinter, Rongta, POS-80, POS-58, Bixolon, Star)
///    via Native In-Process Win32 `winspool.drv` FFI (`RAW` + `XPS_PASS` v4 support + `StartPagePrinter`),
///    smart thermal printer auto-detection, Network LAN TCP socket, and Android Bluetooth SPP.
/// 2. Standalone USB Serial Trigger adapters (e.g. BT-100U / CH340 / PL2303 on COM1..COM12 or AUTO)
///    via Native Win32 `kernel32.dll` Serial FFI.
class CashDrawerService {
  CashDrawerService._();
  static final CashDrawerService instance = CashDrawerService._();

  DateTime? _lastKickTime;
  File? _cachedPs1File;

  /// Universal non-printing ESC/POS + Star kick pulse payload:
  /// - Pin 2 pulse (100ms ON, 500ms OFF): ESC p 0 50 250 -> [0x1B, 0x70, 0x00, 0x32, 0xFA]
  /// - Pin 5 pulse (100ms ON, 500ms OFF): ESC p 1 50 250 -> [0x1B, 0x70, 0x01, 0x32, 0xFA]
  /// - Real-time DLE DC4 pulse Pin 2 & Pin 5 -> [0x10, 0x14, 0x01, 0x00, 0x02] & [0x10, 0x14, 0x01, 0x01, 0x02]
  /// - Star Micronics / Citizen: BEL -> [0x07]
  static const List<int> universalKickBytes = [
    0x1B, 0x70, 0x00, 0x32, 0xFA,
    0x1B, 0x70, 0x01, 0x32, 0xFA,
    0x10, 0x14, 0x01, 0x00, 0x02,
    0x10, 0x14, 0x01, 0x01, 0x02,
    0x07,
  ];

  static const List<String> _virtualPrinterPatterns = [
    'microsoft print to pdf',
    'microsoft xps',
    'xps document writer',
    'onenote',
    'send to onenote',
    'fax',
    'adobe pdf',
    'foxit',
    'cutepdf',
    'primopdf',
    'anydesk printer',
  ];

  static const List<String> _thermalPrinterKeywords = [
    'pos',
    'thermal',
    'receipt',
    'xprinter',
    'xp-',
    'xp58',
    'xp80',
    'rongta',
    'rp-',
    'rp58',
    'rp80',
    'epson',
    'tm-',
    'bixolon',
    'srp-',
    'star',
    'tsp',
    'gprinter',
    'gp-',
    'hprt',
    'zywell',
    '80mm',
    '58mm',
    '80c',
    '58c',
  ];

  static bool isVirtualPrinterName(String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty) return true;
    return _virtualPrinterPatterns.any((pat) => lower.contains(pat));
  }

  static bool looksLikeThermalPrinter(String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty || isVirtualPrinterName(lower)) return false;
    return _thermalPrinterKeywords.any((kw) => lower.contains(kw));
  }

  /// Strips Windows duplicate USB suffix like `"POS-80C (copy 1)"` -> `"pos-80c"`.
  static String _normalizeBasePrinterName(String name) {
    return name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s*\(copy\s*\d+\)\s*$', caseSensitive: false), '')
        .trim();
  }

  /// Returns ordered non-virtual printer names to try for cash drawer ejection.
  Future<List<String>> resolveTargetPrinterCandidates(String? selectedPrinterName) async {
    final candidates = <String>[];
    void addCandidate(String? raw) {
      final clean = raw?.trim() ?? '';
      if (clean.isEmpty || isVirtualPrinterName(clean)) return;
      if (!candidates.any((c) => c.toLowerCase() == clean.toLowerCase())) {
        candidates.add(clean);
      }
    }

    List<Printer> installed = const [];
    try {
      installed = await Printing.listPrinters();
    } catch (e) {
      debugPrint('CashDrawerService: Printing.listPrinters failed: $e');
    }

    final target = selectedPrinterName?.trim() ?? '';
    final targetLower = target.toLowerCase();
    final targetBase = _normalizeBasePrinterName(target);

    if (target.isNotEmpty) {
      // 1a. Exact match among installed available printers
      for (final p in installed) {
        if ((p.name.trim().toLowerCase() == targetLower ||
                p.url.trim().toLowerCase() == targetLower) &&
            p.isAvailable) {
          addCandidate(p.name);
        }
      }
      // 1b. Exact match even if availability flag is false/unknown
      for (final p in installed) {
        if (p.name.trim().toLowerCase() == targetLower ||
            p.url.trim().toLowerCase() == targetLower) {
          addCandidate(p.name);
        }
      }
      // 1c. Windows USB port change match: e.g. "POS-80C" -> "POS-80C (copy 1)"
      if (targetBase.isNotEmpty) {
        for (final p in installed) {
          if (_normalizeBasePrinterName(p.name) == targetBase && p.isAvailable) {
            addCandidate(p.name);
          }
        }
        for (final p in installed) {
          if (_normalizeBasePrinterName(p.name) == targetBase) {
            addCandidate(p.name);
          }
        }
      }
      // 1d. Raw configured name (in case Printing.listPrinters missed a shared/UNC queue)
      addCandidate(target);
    }

    // 2. Installed thermal/POS printers (prefer default + available first)
    for (final p in installed) {
      if (p.isDefault && p.isAvailable && looksLikeThermalPrinter(p.name)) {
        addCandidate(p.name);
      }
    }
    for (final p in installed) {
      if (p.isAvailable && looksLikeThermalPrinter(p.name)) {
        addCandidate(p.name);
      }
    }
    for (final p in installed) {
      if (looksLikeThermalPrinter(p.name)) {
        addCandidate(p.name);
      }
    }

    // 3. OS Default non-virtual printer
    for (final p in installed) {
      if (p.isDefault && p.isAvailable) {
        addCandidate(p.name);
      }
    }
    for (final p in installed) {
      if (p.isDefault) {
        addCandidate(p.name);
      }
    }

    // 4. Any remaining non-virtual physical printer
    for (final p in installed) {
      if (p.isAvailable) {
        addCandidate(p.name);
      }
    }
    for (final p in installed) {
      addCandidate(p.name);
    }

    return candidates;
  }

  /// Opens the cash drawer based on current AppSettings.
  /// Throttled (450ms) for automatic triggers to prevent solenoid strain;
  /// manual triggers (`isManual: true`) bypass throttle.
  Future<DrawerKickResult> openCashDrawer(
    AppSettings settings, {
    bool isManual = false,
  }) async {
    final now = DateTime.now();
    if (!isManual &&
        _lastKickTime != null &&
        now.difference(_lastKickTime!).inMilliseconds < 450) {
      return const DrawerKickResult(success: true, message: 'Drawer already triggered.');
    }

    try {
      DrawerKickResult result;

      // 1. Standalone USB COM Port Trigger (e.g. BT-100U / USB-RJ11 trigger box)
      if (settings.cashDrawerTriggerType == 'com_port') {
        result = await _kickComPort(settings.cashDrawerComPort);
      } else if (settings.printerConnectionType.toLowerCase() == 'network') {
        // 2. Network / LAN / Wi-Fi Thermal Printer (Direct TCP socket)
        result = await _kickNetworkPrinter(settings.printerIpAddress, settings.printerPort);
      } else if (Platform.isWindows) {
        // 3. Windows Desktop Thermal Printer (Native winspool.drv FFI + smart auto-detect + COM fallback)
        result = await _kickWindowsPrinter(settings.selectedPrinterName);
      } else if (Platform.isAndroid) {
        // 4. Android Bluetooth Thermal Printer
        result = await _kickBluetoothPrinter();
      } else if (Platform.isMacOS || Platform.isLinux) {
        // 5. macOS / Linux CUPS raw queue
        result = await _kickCupsPrinter(settings.selectedPrinterName);
      } else {
        result = const DrawerKickResult(
          success: false,
          message: 'Unsupported cash drawer platform configuration.',
        );
      }

      if (result.success) {
        _lastKickTime = DateTime.now();
      }
      return result;
    } catch (e) {
      debugPrint('CashDrawerService error: $e');
      return DrawerKickResult(
        success: false,
        message: 'Failed to open cash drawer: $e',
      );
    }
  }

  // ─── Network Socket Kick ───────────────────────────────────────────────────

  Future<DrawerKickResult> _kickNetworkPrinter(String ip, int port) async {
    Socket? socket;
    try {
      final cleanIp = ip.trim();
      if (cleanIp.isEmpty) {
        return const DrawerKickResult(
          success: false,
          message: 'Network printer IP is not configured.',
        );
      }

      socket = await Socket.connect(cleanIp, port, timeout: const Duration(milliseconds: 1500));
      socket.add(universalKickBytes);
      await socket.flush();
      await Future.delayed(const Duration(milliseconds: 80));
      await socket.close();

      return DrawerKickResult(
        success: true,
        message: 'Drawer pulse sent to network printer ($cleanIp:$port).',
      );
    } catch (e) {
      try {
        await socket?.close();
      } catch (_) {}
      return DrawerKickResult(
        success: false,
        message: 'Could not connect to network printer ($ip:$port): $e',
      );
    }
  }

  // ─── Windows Native FFI Spooler + Smart Printer Resolution ─────────────────

  Future<DrawerKickResult> _kickWindowsPrinter(String? selectedPrinterName) async {
    final candidates = await resolveTargetPrinterCandidates(selectedPrinterName);

    // 1. Try Native Win32 winspool.drv FFI on each resolved printer candidate (< 1ms, no PowerShell!)
    for (final printerName in candidates) {
      final ok = _sendRawBytesWin32Ffi(printerName, universalKickBytes);
      if (ok) {
        return DrawerKickResult(
          success: true,
          message: 'Cash drawer opened via "$printerName".',
        );
      }
    }

    // 2. Secondary fallback: PowerShell Win32 spooler + localhost raw share copy
    if (candidates.isNotEmpty) {
      final primary = candidates.first;
      final psRes = await _kickWindowsPrinterPowerShellFallback(primary);
      if (psRes.success) return psRes;
    }

    // 3. Tertiary fallback: if NO physical printer succeeded (e.g. shop plugged a USB-RJ11 trigger
    //    into a USB port without switching Settings to COM Port mode), scan active USB serial COM ports!
    final autoComRes = _tryAutoScanWindowsComPorts();
    if (autoComRes != null && autoComRes.success) {
      return autoComRes;
    }

    if (candidates.isEmpty) {
      return const DrawerKickResult(
        success: false,
        message: 'No thermal POS printer or USB cash drawer trigger found on Windows. Please select your printer or COM port in Settings.',
      );
    }

    return DrawerKickResult(
      success: false,
      message: 'Could not send drawer pulse to "${candidates.first}". Check that the printer is powered ON and connected.',
    );
  }

  /// Sends raw ESC/POS bytes (e.g. raster receipt or drawer pulse) directly to
  /// an installed Windows printer via Win32 `winspool.drv` FFI.
  bool sendRawBytesToWindowsPrinter(String printerName, List<int> bytes) {
    return _sendRawBytesWin32Ffi(printerName, bytes);
  }

  /// Sends RAW ESC/POS drawer kick bytes directly via Win32 `winspool.drv` FFI.
  /// Supports both v3 (`"RAW"`) and v4 (`"XPS_PASS"`) Windows printer drivers,
  /// including mandatory `StartPagePrinter` / `EndPagePrinter` framing.
  bool _sendRawBytesWin32Ffi(String printerName, List<int> bytes) {
    if (!Platform.isWindows || printerName.trim().isEmpty || bytes.isEmpty) {
      return false;
    }

    try {
      final winspool = ffi.DynamicLibrary.open('winspool.drv');
      final openPrinter = winspool
          .lookupFunction<_OpenPrinterWNative, _OpenPrinterWDart>('OpenPrinterW');
      final startDocPrinter = winspool
          .lookupFunction<_StartDocPrinterWNative, _StartDocPrinterWDart>('StartDocPrinterW');
      final startPagePrinter = winspool
          .lookupFunction<_PrinterHandleBoolNative, _PrinterHandleBoolDart>('StartPagePrinter');
      final writePrinter = winspool
          .lookupFunction<_WritePrinterNative, _WritePrinterDart>('WritePrinter');
      final endPagePrinter = winspool
          .lookupFunction<_PrinterHandleBoolNative, _PrinterHandleBoolDart>('EndPagePrinter');
      final endDocPrinter = winspool
          .lookupFunction<_PrinterHandleBoolNative, _PrinterHandleBoolDart>('EndDocPrinter');
      final closePrinter = winspool
          .lookupFunction<_PrinterHandleBoolNative, _PrinterHandleBoolDart>('ClosePrinter');

      return using((Arena arena) {
        final printerNamePtr = printerName.toNativeUtf16(allocator: arena);
        final phPrinter = arena<ffi.IntPtr>();

        final opened = openPrinter(printerNamePtr, phPrinter, ffi.nullptr);
        if (opened == 0 || phPrinter.value == 0) {
          return false;
        }

        final hPrinter = phPrinter.value;
        try {
          final docInfo = arena<_DocInfo1W>();
          docInfo.ref.pDocName = 'QuickBill Cash Drawer'.toNativeUtf16(allocator: arena);
          docInfo.ref.pOutputFile = ffi.nullptr;
          docInfo.ref.pDatatype = 'RAW'.toNativeUtf16(allocator: arena);

          int jobId = startDocPrinter(hPrinter, 1, docInfo);
          if (jobId == 0) {
            // Windows Type-4 (v4 XPS) printer drivers require "XPS_PASS" for RAW pass-through
            docInfo.ref.pDatatype = 'XPS_PASS'.toNativeUtf16(allocator: arena);
            jobId = startDocPrinter(hPrinter, 1, docInfo);
          }

          if (jobId == 0) {
            return false;
          }

          bool wroteOk = false;
          try {
            final pageStarted = startPagePrinter(hPrinter) != 0;
            final buf = arena<ffi.Uint8>(bytes.length);
            for (int i = 0; i < bytes.length; i++) {
              buf[i] = bytes[i];
            }
            final writtenPtr = arena<ffi.Uint32>();
            final res = writePrinter(hPrinter, buf, bytes.length, writtenPtr);
            wroteOk = res != 0 && writtenPtr.value > 0;
            if (pageStarted) {
              endPagePrinter(hPrinter);
            }
          } finally {
            endDocPrinter(hPrinter);
          }
          return wroteOk;
        } finally {
          closePrinter(hPrinter);
        }
      });
    } catch (e) {
      debugPrint('Win32 FFI winspool kick error for "$printerName": $e');
      return false;
    }
  }

  Future<DrawerKickResult> _kickWindowsPrinterPowerShellFallback(String targetPrinter) async {
    try {
      final scriptFile = await _getOrCreateWindowsKickScript();
      // Use runInShell: false so empty/spaced printer names are passed cleanly via CreateProcessW
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          scriptFile.path,
          '-printerName',
          targetPrinter,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 5));

      final output = (result.stdout as String? ?? '').trim();
      if (result.exitCode == 0) {
        return DrawerKickResult(
          success: true,
          message: output.isNotEmpty ? output : 'Cash drawer ejected via "$targetPrinter".',
        );
      }
    } catch (e) {
      debugPrint('PowerShell fallback kick error: $e');
    }
    return await _fallbackWindowsRawCopy(targetPrinter);
  }

  /// Creates and caches the PowerShell Win32 spooler raw byte injector script (with StartPagePrinter/EndPagePrinter).
  Future<File> _getOrCreateWindowsKickScript() async {
    if (_cachedPs1File != null && await _cachedPs1File!.exists()) {
      return _cachedPs1File!;
    }

    final file = File('${Directory.systemTemp.path}/quickbill_drawer_kick_v2.ps1');

    const script = r'''
param([string]$printerName = "")

if (-not $printerName -or $printerName.Trim() -eq "") {
    try {
        $p = Get-CimInstance Win32_Printer | Where-Object { $_.Name -notmatch "PDF|XPS|OneNote|Fax" -and $_.Default -eq $true } | Select-Object -First 1
        if (-not $p) {
            $p = Get-CimInstance Win32_Printer | Where-Object { $_.Name -notmatch "PDF|XPS|OneNote|Fax" } | Select-Object -First 1
        }
        if ($p) {
            $printerName = $p.Name
        }
    } catch {
        $printerName = ""
    }
}

if (-not $printerName -or $printerName.Trim() -eq "") {
    Write-Host "No installed physical Windows printer found."
    exit 1
}

$csharpCode = @"
using System;
using System.Runtime.InteropServices;

public class RawPrinterHelperV2 {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public class DOCINFOW {
        [MarshalAs(UnmanagedType.LPWStr)] public string pDocName;
        [MarshalAs(UnmanagedType.LPWStr)] public string pOutputFile;
        [MarshalAs(UnmanagedType.LPWStr)] public string pDataType;
    }

    [DllImport("winspool.Drv", EntryPoint = "OpenPrinterW", SetLastError = true, CharSet = CharSet.Unicode, CallingConvention = CallingConvention.StdCall)]
    public static extern bool OpenPrinter([MarshalAs(UnmanagedType.LPWStr)] string szPrinter, out IntPtr hPrinter, IntPtr pd);

    [DllImport("winspool.Drv", EntryPoint = "ClosePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool ClosePrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "StartDocPrinterW", SetLastError = true, CharSet = CharSet.Unicode, CallingConvention = CallingConvention.StdCall)]
    public static extern int StartDocPrinter(IntPtr hPrinter, int level, [In, MarshalAs(UnmanagedType.LPStruct)] DOCINFOW di);

    [DllImport("winspool.Drv", EntryPoint = "EndDocPrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool EndDocPrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "StartPagePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool StartPagePrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "EndPagePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool EndPagePrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "WritePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool WritePrinter(IntPtr hPrinter, IntPtr pBytes, int dwCount, out int dwWritten);

    public static bool SendBytes(string printer, byte[] bytes) {
        IntPtr hPrinter;
        if (!OpenPrinter(printer, out hPrinter, IntPtr.Zero)) {
            return false;
        }

        DOCINFOW di = new DOCINFOW();
        di.pDocName = "QuickBill Cash Drawer";
        di.pDataType = "RAW";

        bool success = false;
        int job = StartDocPrinter(hPrinter, 1, di);
        if (job == 0) {
            di.pDataType = "XPS_PASS";
            job = StartDocPrinter(hPrinter, 1, di);
        }
        if (job > 0) {
            bool page = StartPagePrinter(hPrinter);
            IntPtr pUnmanagedBytes = Marshal.AllocCoTaskMem(bytes.Length);
            Marshal.Copy(bytes, 0, pUnmanagedBytes, bytes.Length);
            int written;
            success = WritePrinter(hPrinter, pUnmanagedBytes, bytes.Length, out written);
            Marshal.FreeCoTaskMem(pUnmanagedBytes);
            if (page) EndPagePrinter(hPrinter);
            EndDocPrinter(hPrinter);
        }
        ClosePrinter(hPrinter);
        return success;
    }
}
"@

try {
    Add-Type -TypeDefinition $csharpCode -ErrorAction SilentlyContinue
} catch {}

$kickBytes = [byte[]]@(27, 112, 0, 50, 250, 27, 112, 1, 50, 250, 16, 20, 1, 0, 2, 16, 20, 1, 1, 2, 7)

try {
    $ok = [RawPrinterHelperV2]::SendBytes($printerName, $kickBytes)
    if ($ok) {
        Write-Host "Drawer kicked successfully via printer: $printerName"
        exit 0
    } else {
        Write-Host "Unable to open printer spooler for: $printerName"
        exit 2
    }
} catch {
    Write-Host "Error sending pulse: $_"
    exit 3
}
''';

    await file.writeAsString(script);
    _cachedPs1File = file;
    return file;
  }

  Future<DrawerKickResult> _fallbackWindowsRawCopy(String printerName) async {
    try {
      if (printerName.isEmpty) {
        return const DrawerKickResult(
          success: false,
          message: 'No printer specified for raw binary copy.',
        );
      }

      final binFile = File('${Directory.systemTemp.path}/quickbill_drawer_kick.bin');
      await binFile.writeAsBytes(universalKickBytes);

      final res = await Process.run(
        'cmd.exe',
        ['/c', 'copy', '/b', binFile.path, '\\\\127.0.0.1\\$printerName'],
        runInShell: false,
      ).timeout(const Duration(seconds: 2));

      if (res.exitCode == 0) {
        return DrawerKickResult(
          success: true,
          message: 'Drawer kick sent via printer share: $printerName',
        );
      }
    } catch (_) {}

    return DrawerKickResult(
      success: false,
      message: 'Could not communicate with Windows printer "$printerName".',
    );
  }

  // ─── USB Serial COM Port Kick (BT-100U / USB-RJ11 Trigger Box) ──────────────

  static const List<int> _comTriggerBytes = [
    0x1B, 0x70, 0x00, 0x32, 0xFA,
    0x1B, 0x70, 0x01, 0x32, 0xFA,
    0x07, 0x31, 0x0D, 0x0A,
  ];

  bool _sendComPortBytesWin32Ffi(String comPort) {
    if (!Platform.isWindows) return false;
    final clean = comPort.trim().toUpperCase();
    if (clean.isEmpty) return false;

    try {
      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      final createFile = kernel32
          .lookupFunction<_CreateFileWNative, _CreateFileWDart>('CreateFileW');
      final buildCommDcb = kernel32
          .lookupFunction<_BuildCommDcbWNative, _BuildCommDcbWDart>('BuildCommDCBW');
      final setCommState = kernel32
          .lookupFunction<_SetCommStateNative, _SetCommStateDart>('SetCommState');
      final writeFile = kernel32
          .lookupFunction<_WriteFileNative, _WriteFileDart>('WriteFile');
      final flushFileBuffers = kernel32
          .lookupFunction<_HandleBoolNative, _HandleBoolDart>('FlushFileBuffers');
      final closeHandle = kernel32
          .lookupFunction<_HandleBoolNative, _HandleBoolDart>('CloseHandle');

      return using((Arena arena) {
        final devicePath = '\\\\.\\$clean'.toNativeUtf16(allocator: arena);
        const int genericWrite = 0x40000000;
        const int genericRead = 0x80000000;
        const int openExisting = 3;

        final hSerial = createFile(
          devicePath,
          genericRead | genericWrite,
          0,
          ffi.nullptr,
          openExisting,
          0,
          0,
        );

        // INVALID_HANDLE_VALUE is -1 (or 0xFFFFFFFFFFFFFFFF on x64)
        if (hSerial == -1 || hSerial == 0) {
          return false;
        }

        try {
          // Configure 9600 8-N-1 (standard for BT-100U / CH340 / PL2303 trigger boxes)
          final dcb = arena<ffi.Uint8>(128);
          dcb.cast<ffi.Uint32>().value = 28; // sizeof(DCB)
          final spec = 'baud=9600 parity=N data=8 stop=1'.toNativeUtf16(allocator: arena);
          if (buildCommDcb(spec, dcb) != 0) {
            setCommState(hSerial, dcb);
          }

          final buf = arena<ffi.Uint8>(_comTriggerBytes.length);
          for (int i = 0; i < _comTriggerBytes.length; i++) {
            buf[i] = _comTriggerBytes[i];
          }
          final written = arena<ffi.Uint32>();
          final ok = writeFile(hSerial, buf, _comTriggerBytes.length, written, ffi.nullptr);
          flushFileBuffers(hSerial);
          return ok != 0 && written.value > 0;
        } finally {
          closeHandle(hSerial);
        }
      });
    } catch (e) {
      debugPrint('Win32 COM port FFI error on $clean: $e');
      return false;
    }
  }

  DrawerKickResult? _tryAutoScanWindowsComPorts({String? skipPort}) {
    if (!Platform.isWindows) return null;
    final skip = skipPort?.trim().toUpperCase();
    // Typical USB-Serial trigger boxes enumerate on COM3..COM9 (check COM3..COM12 first, then COM1..COM2)
    const scanOrder = [
      'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9', 'COM10', 'COM11', 'COM12', 'COM2', 'COM1',
    ];
    for (final port in scanOrder) {
      if (port == skip) continue;
      if (_sendComPortBytesWin32Ffi(port)) {
        return DrawerKickResult(
          success: true,
          message: 'Cash drawer ejected via USB trigger ($port).',
        );
      }
    }
    return null;
  }

  Future<DrawerKickResult> _kickComPort(String comPort) async {
    try {
      final cleanPort = comPort.trim().toUpperCase();
      if (!Platform.isWindows) {
        return const DrawerKickResult(
          success: false,
          message: 'Serial COM trigger is supported on Windows.',
        );
      }

      if (cleanPort.isEmpty || cleanPort == 'AUTO') {
        final autoRes = _tryAutoScanWindowsComPorts();
        if (autoRes != null) return autoRes;
        return const DrawerKickResult(
          success: false,
          message: 'No active USB cash drawer trigger found on COM1–COM12.',
        );
      }

      // 1. Direct Native Win32 Serial FFI on configured COM port (< 1ms)
      if (_sendComPortBytesWin32Ffi(cleanPort)) {
        return DrawerKickResult(
          success: true,
          message: 'Cash drawer ejected via $cleanPort.',
        );
      }

      // 2. If USB trigger changed COM number when replugged into another USB port, auto-scan remaining COM ports!
      final autoFallback = _tryAutoScanWindowsComPorts(skipPort: cleanPort);
      if (autoFallback != null) return autoFallback;

      // 3. PowerShell System.IO.Ports fallback
      final script = '''
try {
  \$port = New-Object System.IO.Ports.SerialPort "$cleanPort", 9600, None, 8, one
  \$port.Open()
  \$bytes = [byte[]]@(27, 112, 0, 50, 250, 7, 49)
  \$port.Write(\$bytes, 0, \$bytes.Length)
  Start-Sleep -Milliseconds 80
  \$port.Close()
  exit 0
} catch {
  exit 1
}
''';
      final res = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
        runInShell: false,
      ).timeout(const Duration(seconds: 3));

      if (res.exitCode == 0) {
        return DrawerKickResult(
          success: true,
          message: 'Cash drawer ejected via $cleanPort.',
        );
      }

      return DrawerKickResult(
        success: false,
        message: 'Could not open $cleanPort. Check USB trigger cable or switch COM port in Settings.',
      );
    } catch (e) {
      return DrawerKickResult(
        success: false,
        message: 'Failed to write to $comPort: $e',
      );
    }
  }

  // ─── Android Bluetooth Kick ────────────────────────────────────────────────

  Future<DrawerKickResult> _kickBluetoothPrinter() async {
    try {
      final bluetooth = BlueThermalPrinter.instance;
      final bool isConnected = await bluetooth.isConnected ?? false;
      if (!isConnected) {
        return const DrawerKickResult(
          success: false,
          message: 'Bluetooth thermal printer is not connected.',
        );
      }

      await bluetooth.writeBytes(Uint8List.fromList(universalKickBytes));
      return const DrawerKickResult(
        success: true,
        message: 'Cash drawer pulse sent via Bluetooth printer.',
      );
    } catch (e) {
      return DrawerKickResult(
        success: false,
        message: 'Bluetooth cash drawer kick error: $e',
      );
    }
  }

  // ─── macOS / Linux CUPS Kick ───────────────────────────────────────────────

  Future<DrawerKickResult> _kickCupsPrinter(String? printerName) async {
    try {
      final binFile = File('${Directory.systemTemp.path}/quickbill_drawer_kick.bin');
      await binFile.writeAsBytes(universalKickBytes);

      final candidates = await resolveTargetPrinterCandidates(printerName);
      final target = candidates.isNotEmpty ? candidates.first : (printerName?.trim() ?? '');

      final args = target.isNotEmpty
          ? ['-d', target, '-o', 'raw', binFile.path]
          : ['-o', 'raw', binFile.path];

      final res = await Process.run('lp', args).timeout(const Duration(seconds: 2));
      if (res.exitCode == 0) {
        return DrawerKickResult(
          success: true,
          message: target.isNotEmpty
              ? 'Drawer kick sent via "$target".'
              : 'Drawer kick sent via CUPS raw queue.',
        );
      }
    } catch (e) {
      debugPrint('CUPS kick error: $e');
    }

    return const DrawerKickResult(
      success: false,
      message: 'Could not send drawer kick on this OS.',
    );
  }
}
