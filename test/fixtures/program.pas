program Sample;
{$mode objfpc}{$H+}
uses SysUtils;

type
  TMyClass = class(TObject)
  private
    FValue: Integer;
  public
    property Value: Integer read FValue write FValue;
    constructor Create(AValue: Integer);
    procedure Show; virtual;
  end;

constructor TMyClass.Create(AValue: Integer);
begin
  FValue := AValue;
end;

procedure TMyClass.Show;
var
  i: Integer;
begin
  for i := 1 to 10 do
  begin
    if i mod 2 = 0 then
      WriteLn(i)
    else
      WriteLn(-i);
  end;
  try
    WriteLn('Hello ''world''');
  except
    on E: Exception do
      WriteLn(E.Message);
  end;
end;

begin
  with TMyClass.Create(42) do
  begin
    Show;
    Value := Value + 1;
  end;
end.
