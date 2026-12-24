/** @file
  Console on COM1 that touches the port only to print or to look for a key:
  no UART setup, no line status polling before a character (uvm-vmm's UART is
  always ready to send) and no timer that polls for input.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/IoLib.h>
#include <Library/TimerLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Protocol/SimpleTextIn.h>
#include <Protocol/SimpleTextInEx.h>
#include <Protocol/SimpleTextOut.h>

#define COM1_DATA         0x3F8
#define COM1_LINE_STATUS  0x3FD
#define DATA_READY        BIT0

#define ESCAPE_POLLS     50
#define ESCAPE_POLL_US   100

#define COLUMNS  80
#define ROWS     25

STATIC EFI_SIMPLE_TEXT_OUTPUT_MODE  mMode = { 1, 0, EFI_TEXT_ATTR (EFI_LIGHTGRAY, EFI_BLACK), 0, 0, TRUE };
STATIC INT32                        mSentAttribute = -1;

STATIC
VOID
Put (
  IN CONST CHAR8  *Text
  )
{
  while (*Text != 0) {
    IoWrite8 (COM1_DATA, *Text++);
  }
}

STATIC
VOID
PutNumber (
  IN UINTN  Value
  )
{
  if (Value >= 10) {
    PutNumber (Value / 10);
  }

  IoWrite8 (COM1_DATA, (UINT8)('0' + Value % 10));
}

STATIC
VOID
SendAttribute (
  VOID
  )
{
  STATIC CONST UINT8  Ansi[8] = { 0, 4, 2, 6, 1, 5, 3, 7 };

  if (mSentAttribute == mMode.Attribute) {
    return;
  }

  if ((mSentAttribute < 0) && (mMode.Attribute == EFI_TEXT_ATTR (EFI_LIGHTGRAY, EFI_BLACK))) {
    mSentAttribute = mMode.Attribute;
    return;
  }

  mSentAttribute = mMode.Attribute;
  Put ((mMode.Attribute & EFI_BRIGHT) != 0 ? "\x1b[0;1;3" : "\x1b[0;3");
  PutNumber (Ansi[mMode.Attribute & 7]);
  Put (";4");
  PutNumber (Ansi[(mMode.Attribute >> 4) & 7]);
  Put ("m");
}

STATIC
EFI_STATUS
EFIAPI
TextReset (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN BOOLEAN                          ExtendedVerification
  )
{
  mMode.Attribute     = EFI_TEXT_ATTR (EFI_LIGHTGRAY, EFI_BLACK);
  mMode.CursorVisible = TRUE;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
OutputString (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN CHAR16                           *String
  )
{
  if (*String != 0) {
    SendAttribute ();
  }

  for ( ; *String != 0; String++) {
    IoWrite8 (COM1_DATA, (*String < 0x80) ? (UINT8)*String : '?');
    switch (*String) {
      case CHAR_BACKSPACE:
        if (mMode.CursorColumn > 0) {
          mMode.CursorColumn--;
        }

        break;
      case CHAR_LINEFEED:
        mMode.CursorRow = MIN (mMode.CursorRow + 1, ROWS - 1);
        break;
      case CHAR_CARRIAGE_RETURN:
        mMode.CursorColumn = 0;
        break;
      default:
        if (++mMode.CursorColumn >= COLUMNS) {
          mMode.CursorColumn = 0;
          mMode.CursorRow    = MIN (mMode.CursorRow + 1, ROWS - 1);
        }
    }
  }

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
TestString (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN CHAR16                           *String
  )
{
  for ( ; *String != 0; String++) {
    if (*String >= 0x80) {
      return EFI_UNSUPPORTED;
    }
  }

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
QueryMode (
  IN  EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN  UINTN                            ModeNumber,
  OUT UINTN                            *Columns,
  OUT UINTN                            *Rows
  )
{
  if (ModeNumber != 0) {
    return EFI_UNSUPPORTED;
  }

  *Columns = COLUMNS;
  *Rows    = ROWS;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
SetAttribute (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN UINTN                            Attribute
  )
{
  if (Attribute > 0x7F) {
    return EFI_UNSUPPORTED;
  }

  mMode.Attribute = (INT32)Attribute;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
ClearScreen (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This
  )
{
  SendAttribute ();
  Put ("\x1b[2J\x1b[H");
  mMode.CursorColumn = 0;
  mMode.CursorRow    = 0;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
SetMode (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN UINTN                            ModeNumber
  )
{
  return ModeNumber == 0 ? ClearScreen (This) : EFI_UNSUPPORTED;
}

STATIC
EFI_STATUS
EFIAPI
SetCursorPosition (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN UINTN                            Column,
  IN UINTN                            Row
  )
{
  if ((Column >= COLUMNS) || (Row >= ROWS)) {
    return EFI_UNSUPPORTED;
  }

  if (((INT32)Column != mMode.CursorColumn) || ((INT32)Row != mMode.CursorRow)) {
    Put ("\x1b[");
    PutNumber (Row + 1);
    Put (";");
    PutNumber (Column + 1);
    Put ("H");
    mMode.CursorColumn = (INT32)Column;
    mMode.CursorRow    = (INT32)Row;
  }

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
EnableCursor (
  IN EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *This,
  IN BOOLEAN                          Visible
  )
{
  mMode.CursorVisible = Visible;
  return EFI_SUCCESS;
}

STATIC EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  mTextOut = {
  TextReset,
  OutputString,
  TestString,
  QueryMode,
  SetMode,
  SetAttribute,
  ClearScreen,
  SetCursorPosition,
  EnableCursor,
  &mMode
};

STATIC EFI_INPUT_KEY  mPending;
STATIC BOOLEAN        mHavePending;

STATIC
BOOLEAN
GetByte (
  OUT UINT8  *Byte
  )
{
  if ((IoRead8 (COM1_LINE_STATUS) & DATA_READY) == 0) {
    return FALSE;
  }

  *Byte = IoRead8 (COM1_DATA);
  return TRUE;
}

/**
  Wait up to 5 ms for the next byte of an escape sequence: the VMM hands over
  one byte at a time when the UART's FIFO is off.
**/
STATIC
BOOLEAN
GetSequenceByte (
  OUT UINT8  *Byte
  )
{
  UINTN  Polls;

  for (Polls = 0; Polls < ESCAPE_POLLS; Polls++) {
    if (GetByte (Byte)) {
      return TRUE;
    }

    MicroSecondDelay (ESCAPE_POLL_US);
  }

  return FALSE;
}

/**
  Turn what the terminal sent into a key. ESC with nothing right behind it is
  the Escape key.
**/
STATIC
BOOLEAN
PollKey (
  OUT EFI_INPUT_KEY  *Key
  )
{
  STATIC CONST UINT8  Letters[] = "ABCDHF";
  STATIC CONST UINT8  Scans[]   = { SCAN_UP, SCAN_DOWN, SCAN_RIGHT, SCAN_LEFT, SCAN_HOME, SCAN_END };
  UINT8               Byte;
  UINTN               Index;

  if (!GetByte (&Byte)) {
    return FALSE;
  }

  Key->ScanCode    = SCAN_NULL;
  Key->UnicodeChar = Byte;
  if (Byte == 0x7F) {
    Key->UnicodeChar = CHAR_BACKSPACE;
  } else if (Byte == '\n') {
    Key->UnicodeChar = CHAR_CARRIAGE_RETURN;
  } else if (Byte == 0x1B) {
    Key->UnicodeChar = CHAR_NULL;
    Key->ScanCode    = SCAN_ESC;
    if (GetSequenceByte (&Byte) && ((Byte == '[') || (Byte == 'O')) && GetSequenceByte (&Byte)) {
      Key->ScanCode = SCAN_NULL;
      for (Index = 0; Index < sizeof (Scans); Index++) {
        if (Byte == Letters[Index]) {
          Key->ScanCode = Scans[Index];
        }
      }

      if ((Byte >= '0') && (Byte <= '9')) {
        if (Byte == '3') {
          Key->ScanCode = SCAN_DELETE;
        }

        while (GetSequenceByte (&Byte) && (Byte != '~')) {
        }
      }
    }
  }

  return (Key->ScanCode != SCAN_NULL) || (Key->UnicodeChar != CHAR_NULL);
}

STATIC
EFI_STATUS
NextKey (
  OUT EFI_INPUT_KEY  *Key
  )
{
  if (mHavePending) {
    mHavePending = FALSE;
    CopyMem (Key, &mPending, sizeof (*Key));
    return EFI_SUCCESS;
  }

  return PollKey (Key) ? EFI_SUCCESS : EFI_NOT_READY;
}

STATIC
VOID
EFIAPI
OnWaitForKey (
  IN EFI_EVENT  Event,
  IN VOID       *Context
  )
{
  if (!mHavePending) {
    mHavePending = PollKey (&mPending);
  }

  if (mHavePending) {
    gBS->SignalEvent (Event);
  }
}

STATIC
EFI_STATUS
EFIAPI
KeyReset (
  IN EFI_SIMPLE_TEXT_INPUT_PROTOCOL  *This,
  IN BOOLEAN                         ExtendedVerification
  )
{
  mHavePending = FALSE;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
ReadKeyStroke (
  IN  EFI_SIMPLE_TEXT_INPUT_PROTOCOL  *This,
  OUT EFI_INPUT_KEY                   *Key
  )
{
  return Key == NULL ? EFI_INVALID_PARAMETER : NextKey (Key);
}

STATIC
EFI_STATUS
EFIAPI
KeyResetEx (
  IN EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  *This,
  IN BOOLEAN                            ExtendedVerification
  )
{
  mHavePending = FALSE;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
ReadKeyStrokeEx (
  IN  EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  *This,
  OUT EFI_KEY_DATA                       *KeyData
  )
{
  if (KeyData == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  ZeroMem (KeyData, sizeof (*KeyData));
  return NextKey (&KeyData->Key);
}

STATIC
EFI_STATUS
EFIAPI
SetState (
  IN EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  *This,
  IN EFI_KEY_TOGGLE_STATE               *KeyToggleState
  )
{
  return KeyToggleState == NULL ? EFI_INVALID_PARAMETER : EFI_SUCCESS;
}

/**
  Accepted, but never called back: only a timer that polls the port could
  tell, and nothing that boots macOS relies on it.
**/
STATIC
EFI_STATUS
EFIAPI
RegisterKeyNotify (
  IN  EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  *This,
  IN  EFI_KEY_DATA                       *KeyData,
  IN  EFI_KEY_NOTIFY_FUNCTION            KeyNotificationFunction,
  OUT VOID                               **NotifyHandle
  )
{
  if ((KeyData == NULL) || (KeyNotificationFunction == NULL) || (NotifyHandle == NULL)) {
    return EFI_INVALID_PARAMETER;
  }

  *NotifyHandle = This;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
UnregisterKeyNotify (
  IN EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  *This,
  IN VOID                               *NotificationHandle
  )
{
  return NotificationHandle == This ? EFI_SUCCESS : EFI_INVALID_PARAMETER;
}

STATIC EFI_SIMPLE_TEXT_INPUT_PROTOCOL  mTextIn = { KeyReset, ReadKeyStroke, NULL };

STATIC EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  mTextInEx = {
  KeyResetEx,
  ReadKeyStrokeEx,
  NULL,
  SetState,
  RegisterKeyNotify,
  UnregisterKeyNotify
};

EFI_STATUS
EFIAPI
UvmConsoleEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_HANDLE  Handle;
  EFI_STATUS  Status;

  gBS->CreateEvent (EVT_NOTIFY_WAIT, TPL_NOTIFY, OnWaitForKey, NULL, &mTextIn.WaitForKey);
  gBS->CreateEvent (EVT_NOTIFY_WAIT, TPL_NOTIFY, OnWaitForKey, NULL, &mTextInEx.WaitForKeyEx);

  Handle = NULL;
  Status = gBS->InstallMultipleProtocolInterfaces (
                  &Handle,
                  &gEfiSimpleTextInProtocolGuid,
                  &mTextIn,
                  &gEfiSimpleTextInputExProtocolGuid,
                  &mTextInEx,
                  &gEfiSimpleTextOutProtocolGuid,
                  &mTextOut,
                  NULL
                  );
  if (EFI_ERROR (Status)) {
    return Status;
  }

  gST->ConsoleInHandle     = Handle;
  gST->ConIn               = &mTextIn;
  gST->ConsoleOutHandle    = Handle;
  gST->ConOut              = &mTextOut;
  gST->StandardErrorHandle = Handle;
  gST->StdErr              = &mTextOut;
  gST->Hdr.CRC32           = 0;
  gBS->CalculateCrc32 ((UINT8 *)gST, gST->Hdr.HeaderSize, &gST->Hdr.CRC32);
  return EFI_SUCCESS;
}
