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
        x, y: Integer;
    end;

    TMyClass = class(TObject)
    private
        fItems: array of Integer;
        fName: string;
    strict protected
        procedure doWork (const aValue: Integer;
                          const bValue: string);
    public
        class var
            count: Integer;
        property items [index: Integer]: Integer read getItem write setItem; default;
        property name: string read fName write fName;
        constructor create;
        destructor destroy; override;
        function sum (const values: array of Integer): Int64; overload;
    end;

function makePoint (ax, ay: Integer): TPoint;

implementation

constructor TMyClass.create;
begin
    inherited create;
    fName := 'it''s';
end;

destructor TMyClass.destroy;
begin
    inherited;
end;

procedure TMyClass.doWork (const aValue: Integer;
                           const bValue: string);
var
    i: Integer;
    s: string;
begin
    s := 'abc' +
         bValue;
    for i := low (fItems) to high (fItems) do
    begin
        if (i mod 2 = 0) and
           (aValue > 0) then
        begin
            writeLn (i);
        end
        else if i = 3 then
            writeLn ('three')
        else
            writeLn ('other');
    end;
    case aValue of
        0, 1:
            writeLn ('small');
        2:
            begin
                writeLn ('two');
            end;
    else
        writeLn ('large');
    end;
    try
        if aValue < 0 then
            raise Exception.create ('negative');
    except
        on e: Exception do
        begin
            writeLn (e.Message);
        end;
    end;
    repeat
        dec (i);
    until i <= 0;
    with fItems do
    begin
        writeLn (length (fItems));
    end;
end;

function TMyClass.sum (const values: array of Integer): Int64;
var
    i: Integer;
begin
    result := 0;
    for i := 0 to high (values) do
        result := result + values[i];
end;

function makePoint (ax, ay: Integer): TPoint;
begin
    result.x := ax;
    result.y := ay;
end;

initialization
    TMyClass.count := 0;
finalization
    writeLn ('bye');
end.
