{$mode delphi}
unit UpFeature;
interface
type
  TBase = class
    property Hidden: Integer read GetHidden;
  end;
  TChild = class(TBase)
    property Hidden;
  end;
  TSealed = class sealed
  end;
procedure ReRaise; safecall;
implementation
procedure ReRaise;
begin
  try
    WriteLn('x');
  except
    raise;
  end;
end;
procedure Test$Identifier;
begin
end;
end.
