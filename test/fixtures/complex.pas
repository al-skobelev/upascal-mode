unit Complex;

{$mode objfpc}{$H+}
{$IFDEF FPC}
{$DEFINE HAS_FPC}
{$ENDIF}

interface

uses
  SysUtils, Classes;

type
  TColor = (clRed, clGreen, clBlue);

  TPoint = record
    X, Y: Integer;
  end;

  TMyClass = class(TObject)
  private
    FItems: array of Integer;
    FName: string;
  strict protected
    procedure DoWork(const AValue: Integer;
                     const BValue: string);
  public
    class var
      Count: Integer;
    property Items[Index: Integer]: Integer read GetItem write SetItem; default;
    property Name: string read FName write FName;
    constructor Create;
    destructor Destroy; override;
    function Sum(const Values: array of Integer): Int64; overload;
  end;

function MakePoint(AX, AY: Integer): TPoint;

implementation

constructor TMyClass.Create;
begin
  inherited Create;
  FName := 'it''s';
end;

destructor TMyClass.Destroy;
begin
  inherited;
end;

procedure TMyClass.DoWork(const AValue: Integer;
                          const BValue: string);
var
  I: Integer;
  S: string;
begin
  S := 'abc' +
       BValue;
  for I := Low(FItems) to High(FItems) do
  begin
    if (I mod 2 = 0) and
       (AValue > 0) then
    begin
      WriteLn(I);
    end
    else if I = 3 then
      WriteLn('three')
    else
      WriteLn('other');
  end;
  case AValue of
    0, 1:
      WriteLn('small');
    2:
      begin
        WriteLn('two');
      end;
  else
    WriteLn('large');
  end;
  try
    if AValue < 0 then
      raise Exception.Create('negative');
  except
    on E: Exception do
    begin
      WriteLn(E.Message);
    end;
  end;
  repeat
    Dec(I);
  until I <= 0;
  with FItems do
  begin
    WriteLn(Length(FItems));
  end;
end;

function TMyClass.Sum(const Values: array of Integer): Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(Values) do
    Result := Result + Values[I];
end;

function MakePoint(AX, AY: Integer): TPoint;
begin
  Result.X := AX;
  Result.Y := AY;
end;

initialization
  TMyClass.Count := 0;
finalization
  WriteLn('bye');
end.
